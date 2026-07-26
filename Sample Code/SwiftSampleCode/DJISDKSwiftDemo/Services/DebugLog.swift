//
//  DebugLog.swift
//  DJISDKSwiftDemo
//
//  Tiny in-app logger: everything goes to the Xcode console (NSLog) AND
//  to an in-memory ring buffer that the FollowMe screen displays, so you
//  can debug in the field without a laptop attached.
//

import Foundation

final class DebugLog {

    static let shared = DebugLog()

    /// Called on the main thread whenever a new line is appended.
    var onLine: ((String) -> Void)?

    /// The most recent lines, oldest first.
    private(set) var lines: [String] = []

    private let maxLines = 200

    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// Log a message. Safe to call from any thread.
    static func log(_ message: String) {
        NSLog("%@", message) // "%@" so % characters in the message are literal
        let line = "\(shared.timeFormatter.string(from: Date())) \(message)"
        DispatchQueue.main.async {
            shared.append(line)
        }
    }

    private func append(_ line: String) {
        lines.append(line)
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        onLine?(line)
    }
}
