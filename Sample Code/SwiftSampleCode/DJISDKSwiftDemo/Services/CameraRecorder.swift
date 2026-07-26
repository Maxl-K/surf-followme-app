//
//  CameraRecorder.swift
//  DJISDKSwiftDemo
//
//  Start/stop SD-card video recording on the aircraft camera.
//  No live view in v1 — footage is retrieved from the SD card afterwards.
//

import Foundation
import DJISDK

final class CameraRecorder {

    private(set) var isRecording = false

    private var camera: DJICamera? {
        return (DJISDKManager.product() as? DJIAircraft)?.camera
    }

    /// Switches the camera into video mode, then starts recording.
    func startRecording(completion: @escaping (Error?) -> Void) {
        guard let camera = camera else {
            completion(NSError(domain: "CameraRecorder", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "No camera (aircraft disconnected?)"
            ]))
            return
        }

        let begin: () -> Void = {
            camera.startRecordVideo { [weak self] error in
                DispatchQueue.main.async {
                    if error == nil { self?.isRecording = true }
                    completion(error)
                }
            }
        }

        // Newer cameras use "flat mode"; the P4P V2 uses the classic mode API.
        if camera.isFlatCameraModeSupported() {
            camera.setFlatMode(.videoNormal) { error in
                if let error = error {
                    DispatchQueue.main.async { completion(error) }
                } else {
                    begin()
                }
            }
        } else {
            camera.setMode(.recordVideo) { error in
                if let error = error {
                    DispatchQueue.main.async { completion(error) }
                } else {
                    begin()
                }
            }
        }
    }

    func stopRecording(completion: @escaping (Error?) -> Void) {
        guard let camera = camera else {
            isRecording = false
            completion(nil)
            return
        }
        camera.stopRecordVideo { [weak self] error in
            DispatchQueue.main.async {
                if error == nil { self?.isRecording = false }
                completion(error)
            }
        }
    }
}
