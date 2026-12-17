import Foundation
import os

/// Logs PTP traffic and Canon events so the first test on a real EOS RP can be diagnosed
/// from Xcode's console (filter by "CanonConnect").
enum DebugLog {
    static let ptp = Logger(subsystem: "CanonConnect", category: "ptp")
    static let events = Logger(subsystem: "CanonConnect", category: "events")

    static func hex(_ value: UInt16) -> String { String(format: "0x%04X", value) }
    static func hex(_ value: UInt32) -> String { String(format: "0x%08X", value) }

    static func bytes(_ data: Data, limit: Int = 64) -> String {
        data.prefix(limit).map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// Live view and empty event polls are too frequent to log every time.
    static func isNoisy(_ code: UInt16) -> Bool {
        code == 0x9153 || code == 0x9116
    }
}
