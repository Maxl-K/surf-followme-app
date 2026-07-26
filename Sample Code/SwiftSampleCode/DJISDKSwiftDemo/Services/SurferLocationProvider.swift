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
