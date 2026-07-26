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
