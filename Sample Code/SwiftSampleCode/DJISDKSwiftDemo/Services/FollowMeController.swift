//
//  FollowMeController.swift
//  DJISDKSwiftDemo
//
//  Thin wrapper around DJIFollowMeMissionOperator:
//  start / stop the mission, push surfer coordinates, report state.
//

import Foundation
import CoreLocation
import DJISDK

final class FollowMeController {

    /// Human-readable mission state, pushed on the main thread.
    var onStateChange: ((String) -> Void)?

    private var operatorRef: DJIFollowMeMissionOperator? {
        return DJISDKManager.missionControl()?.followMeMissionOperator()
    }

    /// Starts a Follow Me mission at the given initial surfer position.
    /// The aircraft keeps its current altitude and turns its nose toward
    /// the follow position.
    func start(at coordinate: CLLocationCoordinate2D,
               completion: @escaping (Error?) -> Void) {
        guard let missionOperator = operatorRef else {
            completion(NSError(domain: "FollowMe", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Mission control unavailable (SDK not registered?)"
            ]))
            return
        }

        listenToState(of: missionOperator)

        let mission = DJIFollowMeMission()
        mission.followMeCoordinate = coordinate
        mission.heading = .towardFollowPosition

        missionOperator.start(mission) { error in
            DispatchQueue.main.async { completion(error) }
        }
    }

    /// Pushes the latest surfer coordinate. Must be called regularly
    /// (>= 1 Hz) while the mission is executing, or the mission heartbeat
    /// times out.
    @discardableResult
    func updateTarget(_ coordinate: CLLocationCoordinate2D) -> Error? {
        return operatorRef?.updateFollowMeCoordinate(coordinate)
    }

    func stop(completion: @escaping (Error?) -> Void) {
        guard let missionOperator = operatorRef else {
            completion(nil)
            return
        }
        missionOperator.stopMission { error in
            DispatchQueue.main.async { completion(error) }
        }
    }

    var isExecuting: Bool {
        return operatorRef?.currentState == .executing
    }

    /// Minimum altitude (meters above takeoff point) DJI requires before a
    /// Follow Me mission may start.
    static let minimumStartAltitude: Double = 10

    /// Checks whether the aircraft is in a state where a Follow Me mission
    /// can start. Returns a human-readable problem, or nil if all good.
    static func preflightIssue() -> String? {
        guard let keyManager = DJISDKManager.keyManager() else {
            return "SDK not ready"
        }
        guard let flyingKey = DJIFlightControllerKey(param: DJIFlightControllerParamIsFlying),
              keyManager.getValueFor(flyingKey)?.boolValue == true else {
            return "Aircraft is not flying — take off first"
        }
        if let altKey = DJIFlightControllerKey(param: DJIFlightControllerParamAltitudeInMeters),
           let altitude = keyManager.getValueFor(altKey)?.value as? NSNumber,
           altitude.doubleValue < minimumStartAltitude {
            return String(format: "Altitude %.1fm — climb above %.0fm before starting Follow",
                          altitude.doubleValue, minimumStartAltitude)
        }
        return nil
    }

    // MARK: - State listening

    private var isListening = false

    private func listenToState(of missionOperator: DJIFollowMeMissionOperator) {
        guard !isListening else { return }
        isListening = true
        missionOperator.addListener(toEvents: self, with: .main) { [weak self] event in
            self?.onStateChange?(Self.describe(event.currentState))
        }
    }

    static func describe(_ state: DJIFollowMeMissionState) -> String {
        switch state {
        case .unknown: return "Unknown"
        case .disconnected: return "Disconnected"
        case .recovering: return "Recovering"
        case .notSupported: return "Not supported"
        case .readyToStart: return "Ready to start"
        case .executing: return "Executing"
        @unknown default: return "Unknown (\(state.rawValue))"
        }
    }

    deinit {
        DJISDKManager.missionControl()?.followMeMissionOperator().removeListener(self)
    }
}
