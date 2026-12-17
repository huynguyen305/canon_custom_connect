import Foundation
import os

/// Logs PTP traffic and Canon events to the system log (Xcode console, filter "CanonConnect")
/// and to an in-app ring buffer the user can share from Kết nối > Nhật ký chẩn đoán.
/// The in-app copy matters because the app is installed from Windows, with no Mac console.
enum DebugLog {
    static let ptp = Logger(subsystem: "CanonConnect", category: "ptp")
    static let events = Logger(subsystem: "CanonConnect", category: "events")

    private static let lock = NSLock()
    private static var lines: [String] = []
    private static let maxLines = 3000
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    /// Adds a line to the in-app log and the system log.
    static func note(_ message: String) {
        let line = "\(stamp.string(from: Date())) \(message)"
        lock.lock()
        lines.append(line)
        if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
        lock.unlock()
        events.info("\(message, privacy: .public)")
    }

    static func snapshot() -> String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }

    /// Writes the log to a temporary .txt file for the share sheet.
    static func exportFile() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("canonconnect-log.txt")
        let header = "CanonConnect \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?")\n"
        do {
            try (header + snapshot()).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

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
