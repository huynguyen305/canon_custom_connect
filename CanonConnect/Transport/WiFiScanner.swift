import Foundation
import Network
import EOSCore

/// Finds a camera on the local Wi-Fi without multicast (multicast needs an Apple entitlement
/// that free signing cannot get): it simply tries TCP 15740 on every address of the subnet.
enum WiFiScanner {
    /// IPv4 address of the Wi-Fi interface (en0), if the phone has joined a network.
    static func localIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var result: String?
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            guard let addr = iface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: iface.ifa_name)
            guard name == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                result = String(cString: host)
            }
        }
        return result
    }

    /// Tries every address near `ip` in small batches and returns the first one that accepts
    /// a TCP connection on the PTP/IP port.
    static func findPTPIPHost(near ip: String, batch: Int = 24, timeout: TimeInterval = 0.8) async -> String? {
        let candidates = SubnetProbe.candidates(forLocalIPv4: ip)
        var index = 0
        while index < candidates.count {
            let slice = Array(candidates[index..<min(index + batch, candidates.count)])
            index += batch
            let hit = await withTaskGroup(of: String?.self) { group -> String? in
                for host in slice {
                    group.addTask { await isOpen(host: host, timeout: timeout) ? host : nil }
                }
                var found: String?
                for await r in group where found == nil {
                    if let r { found = r }
                }
                group.cancelAll()
                return found
            }
            if let hit {
                DebugLog.ptp.info("Wi-Fi scan found PTP/IP at \(hit, privacy: .public)")
                return hit
            }
        }
        return nil
    }

    static func isOpen(host: String, timeout: TimeInterval) async -> Bool {
        guard let port = NWEndpoint.Port(rawValue: PTPIP.port) else { return false }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let queue = DispatchQueue(label: "probe.\(host)")
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let once = Once()
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.fire() { cont.resume(returning: true) }
                    conn.cancel()
                case .failed, .cancelled:
                    if once.fire() { cont.resume(returning: false) }
                case .waiting:
                    if once.fire() { cont.resume(returning: false) }
                    conn.cancel()
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                if once.fire() { cont.resume(returning: false) }
                conn.cancel()
            }
        }
    }
}

/// Makes sure a continuation is resumed only once across callbacks.
private final class Once {
    private var done = false
    private let lock = NSLock()
    func fire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
