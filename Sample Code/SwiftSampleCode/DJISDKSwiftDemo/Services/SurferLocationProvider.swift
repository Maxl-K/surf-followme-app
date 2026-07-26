//
//  SurferLocationProvider.swift
//  DJISDKSwiftDemo
//
//  Abstraction over "where is the surfer right now?".
//  v1 ships with a simulated provider; later you swap in a real one
//  fed by the surfer's waterproof phone (e.g. via network messages).
//

import Foundation
import CoreLocation

protocol SurferLocationProviderDelegate: AnyObject {
    func surferLocationProvider(_ provider: SurferLocationProvider,
                                didUpdate coordinate: CLLocationCoordinate2D)

    /// Called when the provider can't deliver fixes and knows why
    /// (permission denied, poor accuracy, ...). Optional.
    func surferLocationProvider(_ provider: SurferLocationProvider,
                                statusDidChange status: String)
}

extension SurferLocationProviderDelegate {
    // Default empty implementation makes the status method optional.
    func surferLocationProvider(_ provider: SurferLocationProvider,
                                statusDidChange status: String) {}
}

protocol SurferLocationProvider: AnyObject {
    var delegate: SurferLocationProviderDelegate? { get set }
    func start()
    func stop()
}

/// Fakes a surfer drifting in a slow circle (~10 m radius) around a center
/// point, emitting one coordinate per second — roughly what a real phone
/// on a surfer would send.
final class SimulatedSurferProvider: SurferLocationProvider {

    weak var delegate: SurferLocationProviderDelegate?

    private let center: CLLocationCoordinate2D
    private var angle: Double = 0
    private var timer: Timer?

    private let radiusMeters: Double = 10
    private let angularSpeedPerTick: Double = 2 * .pi / 60   // one lap per minute

    init(center: CLLocationCoordinate2D) {
        self.center = center
    }

    func start() {
        stop()
        timer = Timer.scheduledTimer(timeInterval: 1.0,
                                     target: self,
                                     selector: #selector(tick),
                                     userInfo: nil,
                                     repeats: true)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    @objc private func tick() {
        angle += angularSpeedPerTick
        // Meters -> degrees (small-distance approximation).
        let dLat = (radiusMeters * cos(angle)) / 111_320.0
        let dLon = (radiusMeters * sin(angle)) / (111_320.0 * cos(center.latitude * .pi / 180))
        let coordinate = CLLocationCoordinate2D(latitude: center.latitude + dLat,
                                                longitude: center.longitude + dLon)
        delegate?.surferLocationProvider(self, didUpdate: coordinate)
    }
}
/// Real provider: uses this device's own GPS (Core Location) as the follow
/// target. For v1 field tests the shore phone is the "surfer"; walk around
/// and the aircraft follows you.
///
/// Safety behavior:
/// - Fixes worse than `maxHorizontalAccuracy` are discarded.
/// - A 1 Hz heartbeat re-emits the last good fix so the mission heartbeat
///   never starves while you stand still (Core Location only fires on
///   movement).
/// - If the last fix is older than `maxFixAge`, the heartbeat emits nothing;
///   the mission then times out and the aircraft brakes to a hover instead
///   of chasing stale data.
final class DeviceLocationProvider: NSObject, SurferLocationProvider {

    weak var delegate: SurferLocationProviderDelegate?

    private let manager = CLLocationManager()
    private var heartbeat: Timer?
    private var lastFix: CLLocation?

    private let maxHorizontalAccuracy: CLLocationAccuracy = 20   // meters
    private let maxFixAge: TimeInterval = 5                      // seconds

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .otherNavigation
    }

    func start() {
        stop()
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
        heartbeat = Timer.scheduledTimer(timeInterval: 1.0,
                                         target: self,
                                         selector: #selector(heartbeatTick),
                                         userInfo: nil,
                                         repeats: true)
    }

    func stop() {
        manager.stopUpdatingLocation()
        heartbeat?.invalidate()
        heartbeat = nil
        lastFix = nil
    }

    @objc private func heartbeatTick() {
        guard let fix = lastFix, -fix.timestamp.timeIntervalSinceNow < maxFixAge else {
            return // stale or no fix: stay silent, let the mission time out safely
        }
        delegate?.surferLocationProvider(self, didUpdate: fix.coordinate)
    }
}

extension DeviceLocationProvider: CLLocationManagerDelegate {

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        guard location.horizontalAccuracy > 0,
              location.horizontalAccuracy <= maxHorizontalAccuracy else {
            // Low-quality fix: reject it, but tell the UI why we're waiting.
            delegate?.surferLocationProvider(
                self,
                statusDidChange: String(format: "GPS accuracy \u{00B1}%.0fm (need \u{2264}%.0fm)",
                                        location.horizontalAccuracy, maxHorizontalAccuracy))
            return
        }
        lastFix = location
        delegate?.surferLocationProvider(self, didUpdate: location.coordinate)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // This delegate method is only invoked on iOS 14+, but the compiler
        // still needs the availability guard because our target is iOS 13.
        guard #available(iOS 14.0, *) else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.startUpdatingLocation()
        case .denied, .restricted:
            DebugLog.log("Location permission denied — device provider cannot deliver fixes")
            delegate?.surferLocationProvider(self, statusDidChange: "Location permission denied")
        default:
            break // .notDetermined: waiting for the user's answer
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DebugLog.log("Core Location error: \(error.localizedDescription)")
    }
}