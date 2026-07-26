//
//  FollowMeViewController.swift
//  DJISDKSwiftDemo
//
//  Control screen for autonomously following the surfer:
//  - Simulator toggle (safe indoor testing)
//  - Start Follow / Stop
//  - Record start/stop (SD card)
//  - Return To Home
//
//  All UI is built in code (viewDidLoad) — no storyboard outlets needed.
//

import UIKit
import CoreLocation
import DJISDK

class FollowMeViewController: UIViewController {

    // MARK: - Services

    private let followMe = FollowMeController()
    private let recorder = CameraRecorder()
    private var surferProvider: SurferLocationProvider?

    /// Set when Start Follow is tapped; the mission launches at the first
    /// good GPS fix delivered by the provider (never at a guessed location).
    private var pendingMissionStart = false

    /// Center for the simulated surfer & simulator home. Matches the DJI
    /// sample simulator location (Shenzhen). Only used in simulator mode.
    private let simulatedHome = CLLocationCoordinate2DMake(22.5300, 114.0000)

    private var lastSurferCoordinate: CLLocationCoordinate2D?

    // MARK: - UI

    private let missionStateLabel = UILabel()
    private let surferCoordLabel = UILabel()
    private let recordStateLabel = UILabel()
    private let batteryLabel = UILabel()
    private let simulatorSwitch = UISwitch()
    private let startButton = UIButton(type: .system)
    private let stopButton = UIButton(type: .system)
    private let recordButton = UIButton(type: .system)
    private let rthButton = UIButton(type: .system)
    private let consoleView = UITextView()

    private var lastProviderStatus: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Follow Me"
        view.backgroundColor = .systemBackground
        buildUI()

        followMe.onStateChange = { [weak self] state in
            self?.missionStateLabel.text = "Mission: \(state)"
            DebugLog.log("Mission state → \(state)")
        }
        refreshMissionState()
        attachConsole()
        startBatteryListener()
    }

    deinit {
        DJISDKManager.keyManager()?.stopAllListening(ofListeners: self)
    }

    // MARK: - Actions

    @objc private func simulatorSwitchChanged() {
        guard let simulator = (DJISDKManager.product() as? DJIAircraft)?
            .flightController?.simulator else {
            showAlert("No flight controller / simulator available.")
            simulatorSwitch.setOn(false, animated: true)
            return
        }

        if simulatorSwitch.isOn {
            DebugLog.log("Starting simulator at \(simulatedHome.latitude), \(simulatedHome.longitude)")
            simulator.start(withLocation: simulatedHome,
                            updateFrequency: 30,
                            gpsSatellitesNumber: 12) { [weak self] error in
                if let error = error {
                    DebugLog.log("Simulator start failed: \(error.localizedDescription)")
                    self?.showAlert("Simulator start failed: \(error.localizedDescription)")
                    self?.simulatorSwitch.setOn(false, animated: true)
                }
            }
        } else {
            DebugLog.log("Stopping simulator")
            simulator.stop { [weak self] error in
                if let error = error {
                    self?.showAlert("Simulator stop failed: \(error.localizedDescription)")
                }
            }
        }
    }

    @objc private func startFollowTapped() {
        // Preflight: DJI rejects Follow Me unless the aircraft is already
        // airborne above ~10 m. Fail fast with a clear message instead of
        // a cryptic mission error.
        if let issue = FollowMeController.preflightIssue() {
            DebugLog.log("Preflight: \(issue)")
            showAlert(issue)
            return
        }

        // Stop any provider left over from a previous run — its timer would
        // otherwise keep it alive and emitting forever.
        surferProvider?.stop()
        surferProvider = nil
        surferCoordLabel.text = "Surfer: —"

        // Pick the target source: fake circling surfer in simulator mode,
        // this phone's own GPS for real flight.
        let provider: SurferLocationProvider
        if simulatorSwitch.isOn {
            provider = SimulatedSurferProvider(center: simulatedHome)
        } else {
            provider = DeviceLocationProvider()
        }
        provider.delegate = self
        surferProvider = provider

        // Don't start the mission yet — wait for the first verified fix
        // (see surferLocationProvider(_:didUpdate:)).
        pendingMissionStart = true
        missionStateLabel.text = "Mission: Waiting for target GPS…"
        DebugLog.log("Start Follow tapped — provider: \(simulatorSwitch.isOn ? "simulated" : "device GPS")")
        provider.start()
    }

    @objc private func stopTapped() {
        stopFollowing { [weak self] error in
            if let error = error {
                self?.showAlert("Stop failed: \(error.localizedDescription)")
            }
        }
    }

    @objc private func recordTapped() {
        if recorder.isRecording {
            recorder.stopRecording { [weak self] error in
                self?.updateRecordUI()
                if let error = error {
                    self?.showAlert("Stop recording failed: \(error.localizedDescription)")
                }
            }
        } else {
            recorder.startRecording { [weak self] error in
                self?.updateRecordUI()
                if let error = error {
                    self?.showAlert("Start recording failed: \(error.localizedDescription)")
                }
            }
        }
    }

    @objc private func rthTapped() {
        let alert = UIAlertController(
            title: "Return To Home",
            message: "Stop following and fly the aircraft back to its home point?",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Return Home", style: .destructive) { [weak self] _ in
            self?.performRTH()
        })
        present(alert, animated: true)
    }

    // MARK: - Logic

    private func stopFollowing(completion: @escaping (Error?) -> Void) {
        pendingMissionStart = false
        surferProvider?.stop()
        surferProvider = nil
        followMe.stop { [weak self] error in
            self?.refreshMissionState()
            completion(error)
        }
    }

    private func performRTH() {
        DebugLog.log("RTH requested")
        stopFollowing { [weak self] _ in
            guard let fc = (DJISDKManager.product() as? DJIAircraft)?.flightController else {
                self?.showAlert("No flight controller — is the aircraft connected?")
                return
            }
            fc.startGoHome { error in
                if let error = error {
                    DebugLog.log("RTH failed: \(error.localizedDescription)")
                    self?.showAlert("RTH failed: \(error.localizedDescription)")
                } else {
                    DebugLog.log("RTH started")
                    self?.missionStateLabel.text = "Mission: Returning home"
                }
            }
        }
    }

    private func refreshMissionState() {
        let state = DJISDKManager.missionControl()?
            .followMeMissionOperator().currentState ?? .unknown
        missionStateLabel.text = "Mission: \(FollowMeController.describe(state))"
    }

    private func updateRecordUI() {
        let recording = recorder.isRecording
        recordStateLabel.text = recording ? "Recording: ON" : "Recording: off"
        recordStateLabel.textColor = recording ? .systemRed : .secondaryLabel
        recordButton.setTitle(recording ? "Stop Recording" : "Start Recording", for: .normal)
    }

    private func showAlert(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    // MARK: - Debug console & battery

    private func attachConsole() {
        consoleView.text = DebugLog.shared.lines.joined(separator: "\n")
        DebugLog.shared.onLine = { [weak self] _ in
            guard let self = self else { return }
            self.consoleView.text = DebugLog.shared.lines.joined(separator: "\n")
            let end = NSRange(location: (self.consoleView.text as NSString).length, length: 0)
            self.consoleView.scrollRangeToVisible(end)
        }
        DebugLog.log("FollowMe screen ready")
    }

    private func startBatteryListener() {
        guard let key = DJIBatteryKey(param: DJIBatteryParamChargeRemainingInPercent),
              let keyManager = DJISDKManager.keyManager() else { return }

        let show: (NSNumber?) -> Void = { [weak self] pct in
            guard let pct = pct else { return }
            self?.batteryLabel.text = "Battery: \(pct.intValue)%"
            self?.batteryLabel.textColor = pct.intValue <= 25 ? .systemRed : .secondaryLabel
        }

        // Current value (may be nil if no aircraft connected yet)...
        show(keyManager.getValueFor(key)?.value as? NSNumber)
        // ...then live updates.
        keyManager.startListeningForChanges(on: key, withListener: self) { _, newValue in
            show(newValue?.value as? NSNumber)
        }
    }

    // MARK: - UI construction

    private func buildUI() {
        missionStateLabel.text = "Mission: —"
        missionStateLabel.font = .preferredFont(forTextStyle: .headline)

        surferCoordLabel.text = "Surfer: —"
        surferCoordLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        surferCoordLabel.textColor = .secondaryLabel

        recordStateLabel.text = "Recording: off"
        recordStateLabel.textColor = .secondaryLabel

        batteryLabel.text = "Battery: —"
        batteryLabel.textColor = .secondaryLabel

        let simulatorLabel = UILabel()
        simulatorLabel.text = "Simulator"
        simulatorSwitch.addTarget(self, action: #selector(simulatorSwitchChanged), for: .valueChanged)
        let simulatorRow = UIStackView(arrangedSubviews: [simulatorLabel, simulatorSwitch])
        simulatorRow.spacing = 12

        configure(startButton, title: "Start Follow", color: .systemGreen, action: #selector(startFollowTapped))
        configure(stopButton, title: "Stop", color: .systemOrange, action: #selector(stopTapped))
        configure(recordButton, title: "Start Recording", color: .systemBlue, action: #selector(recordTapped))
        configure(rthButton, title: "Return To Home", color: .systemRed, action: #selector(rthTapped))

        let stack = UIStackView(arrangedSubviews: [
            missionStateLabel, surferCoordLabel, recordStateLabel, batteryLabel, simulatorRow,
            startButton, stopButton, recordButton, rthButton
        ])
        stack.axis = .vertical
        stack.spacing = 14
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        consoleView.isEditable = false
        consoleView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        consoleView.backgroundColor = UIColor.black.withAlphaComponent(0.85)
        consoleView.textColor = .green
        consoleView.layer.cornerRadius = 6
        consoleView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(consoleView)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 40),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -40),

            consoleView.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 16),
            consoleView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            consoleView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            consoleView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
        ])
    }

    private func configure(_ button: UIButton, title: String, color: UIColor, action: Selector) {
        button.setTitle(title, for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.backgroundColor = color
        button.layer.cornerRadius = 8
        button.heightAnchor.constraint(equalToConstant: 46).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
    }
}

// MARK: - SurferLocationProviderDelegate

extension FollowMeViewController: SurferLocationProviderDelegate {

    func surferLocationProvider(_ provider: SurferLocationProvider,
                                didUpdate coordinate: CLLocationCoordinate2D) {
        lastSurferCoordinate = coordinate
        surferCoordLabel.text = String(format: "Surfer: %.6f, %.6f",
                                       coordinate.latitude, coordinate.longitude)

        if pendingMissionStart {
            // First good fix: launch the mission exactly at the target.
            pendingMissionStart = false
            DebugLog.log(String(format: "First fix %.6f, %.6f — starting mission",
                                coordinate.latitude, coordinate.longitude))
            followMe.start(at: coordinate) { [weak self] error in
                guard let self = self else { return }
                if let error = error {
                    DebugLog.log("Mission start failed: \(error.localizedDescription)")
                    self.stopFollowing { _ in }
                    self.showAlert("Start failed: \(error.localizedDescription)")
                    return
                }
                DebugLog.log("Mission start accepted")
                self.refreshMissionState()
            }
            return
        }

        // Heartbeat: only meaningful while the mission is executing.
        // (Between start(at:) and the executing state, updates would just
        // fail with "Command cannot be executed".)
        if followMe.isExecuting, let error = followMe.updateTarget(coordinate) {
            DebugLog.log("updateFollowMeCoordinate error: \(error.localizedDescription)")
        }
    }

    func surferLocationProvider(_ provider: SurferLocationProvider,
                                statusDidChange status: String) {
        // Log each *distinct* status once (fixes arrive at 1 Hz — don't spam).
        if status != lastProviderStatus {
            lastProviderStatus = status
            DebugLog.log("Provider: \(status)")
        }
        // Only relevant while we're waiting for the first usable fix.
        if pendingMissionStart {
            missionStateLabel.text = "Mission: Waiting — \(status)"
        }
    }
}
