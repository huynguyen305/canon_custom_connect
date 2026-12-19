import Foundation
import Network
import EOSCore

/// Wi-Fi transport: PTP over IP (CIPA DC-005) on TCP 15740, with the camera in its
/// "Remote control (EOS Utility)" Wi-Fi mode.
///
/// The order matters and follows what Canon's EOS Utility does (recorded by the Groundglass
/// project on an EOS R6 Mark III, 2026-10-29):
/// 1. "Discover" the camera: SSDP search, then GET its UPnP description on port 49152.
///    Without this the camera silently drops the pairing request (the v0.2 failure).
/// 2. Init_Command_Request with a fixed GUID and name. The first time, the camera asks on its
///    screen to confirm; later it reconnects without asking while GUID and name stay the same.
/// 3. Init_Event_Request on a second connection.
/// 4. GetDeviceInfo, then OpenSession(0x41), both as transaction 0.
final class PTPIPTransport: PTPTransport {
    let host: String
    let kind: TransportKind = .wifi
    private(set) var description: CanonUPnP.Description?
    /// Called once, from any thread, when the camera stops answering: it was turned off,
    /// went to sleep or left the Wi-Fi. The app then reconnects by itself.
    var onLinkLost: (() -> Void)?
    private let lostOnce = ResumeOnce()
    private var closing = false
    private var connected = false
    private var command: NWConnection?
    private var event: NWConnection?
    private var commandBuffer = Data()
    private let lock = AsyncLock()
    private var transactionID: UInt32 = 0
    private var eventTask: Task<Void, Never>?
    private let queue = DispatchQueue(label: "ptpip")

    /// The name the camera shows and remembers. Keep it fixed: the pairing is tied to it.
    static let friendlyName = "CanonConnect"

    init(host: String) {
        self.host = host
    }

    var displayName: String { description?.modelName ?? description?.friendlyName ?? "Canon EOS (\(host))" }

    static var hostGUID: [UInt8] {
        let key = "ptpip.guid"
        if let saved = UserDefaults.standard.data(forKey: key), saved.count == 16 {
            return [UInt8](saved)
        }
        let u = UUID().uuid
        let bytes = [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15]
        UserDefaults.standard.set(Data(bytes), forKey: key)
        return bytes
    }

    /// Forgets this phone's identity, so the camera treats it as a new device (pair again).
    static func resetIdentity() {
        UserDefaults.standard.removeObject(forKey: "ptpip.guid")
    }

    static var parameters: NWParameters {
        let p = NWParameters.tcp
        p.requiredInterfaceType = .wifi
        return p
    }

    // MARK: Discovery

    /// Step 1: what EOS Utility does just before it connects.
    @discardableResult
    func discover() async throws -> CanonUPnP.Description {
        await Self.ssdpSearch(host: host)
        let d = try await Self.fetchDescription(host: host)
        description = d
        DebugLog.note("Wi-Fi: \(host) answers as \(d.modelName ?? "?") (\(d.friendlyName ?? "?")), mode \(d.mode)")
        return d
    }

    /// Unicast SSDP M-SEARCH to the camera. The reply is only logged: what counts is that the
    /// camera saw the search. Multicast would need an Apple entitlement that free signing lacks.
    static func ssdpSearch(host: String) async {
        guard let port = NWEndpoint.Port(rawValue: CanonUPnP.ssdpPort) else { return }
        let params = NWParameters.udp
        params.requiredInterfaceType = .wifi
        let c = NWConnection(host: NWEndpoint.Host(host), port: port, using: params)
        let q = DispatchQueue(label: "ssdp")
        let reply: String? = await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            let once = ResumeOnce()
            q.asyncAfter(deadline: .now() + 1.5) {
                if once.claim() { c.cancel(); cont.resume(returning: nil) }
            }
            c.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    c.send(content: Data(CanonUPnP.searchRequest().utf8), completion: .contentProcessed { _ in })
                    c.receiveMessage { data, _, _, _ in
                        if once.claim() {
                            c.cancel()
                            cont.resume(returning: data.map { String(decoding: $0, as: UTF8.self) })
                        }
                    }
                case .failed, .cancelled:
                    if once.claim() { cont.resume(returning: nil) }
                default:
                    break
                }
            }
            c.start(queue: q)
        }
        DebugLog.note("Wi-Fi: SSDP to \(host) -> \(reply.map { String($0.prefix(160)) } ?? "no answer")")
    }

    /// GET /upnp/CameraDevDesc.xml on port 49152. Throws when nothing answers there.
    static func fetchDescription(host: String, timeout: TimeInterval = 3) async throws -> CanonUPnP.Description {
        guard let port = NWEndpoint.Port(rawValue: CanonUPnP.descriptionPort) else { throw TransportError.notConnected }
        let c = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
        let q = DispatchQueue(label: "upnp")
        defer { c.cancel() }
        try await open(c, queue: q, timeout: timeout)
        try await write(c, Data(CanonUPnP.descriptionRequest(host: host).utf8))
        var body = Data()
        while !CanonUPnP.descriptionComplete(body) {
            let chunk = try await receive(c, queue: q, timeout: timeout)
            if chunk.isEmpty { break }
            body.append(chunk)
            if body.count > 256_000 { break }
        }
        guard !body.isEmpty else { throw TransportError.badResponse }
        return CanonUPnP.parseDescription(body)
    }

    // MARK: Connect

    /// Steps 2 to 4. `pairingWait` leaves time for the user to press OK on the camera.
    func connect(pairingWait: TimeInterval = 60) async throws {
        guard let port = NWEndpoint.Port(rawValue: PTPIP.port) else { throw TransportError.notConnected }
        let cmd = NWConnection(host: NWEndpoint.Host(host), port: port, using: Self.parameters)
        try await Self.open(cmd, queue: queue, timeout: 5)
        command = cmd
        try await Self.write(cmd, PTPIP.initCommandRequest(guid: Self.hostGUID, name: Self.friendlyName))
        DebugLog.note("Wi-Fi: Init_Command_Request sent, waiting up to \(Int(pairingWait)) s for the camera")
        let ack = try await readPacket(cmd, timeout: pairingWait)
        switch PTPIPPacketType(rawValue: ack.type) {
        case .initCommandAck?:
            break
        case .initFail?:
            let reason = PTPIP.initFailReason(ack.body)
            DebugLog.note("Wi-Fi: Init_Fail reason \(DebugLog.hex(reason))")
            throw TransportError.handshakeFailed(tr("máy ảnh từ chối ghép đôi (mã %@). Chọn lại EOS Utility trên máy rồi thử lại.", "\(DebugLog.hex(reason))"))
        default:
            throw TransportError.handshakeFailed(tr("gói trả lời không đúng (loại %@)", "\(ack.type)"))
        }
        guard let connectionNumber = ByteReader(ack.body).u32(at: 0) else { throw TransportError.badResponse }
        DebugLog.note("Wi-Fi: paired, connection number \(connectionNumber), camera says \(Self.ackName(ack.body) ?? "?")")

        let evt = NWConnection(host: NWEndpoint.Host(host), port: port, using: Self.parameters)
        try await Self.open(evt, queue: queue, timeout: 5)
        event = evt
        try await Self.write(evt, PTPIP.initEventRequest(connectionNumber: connectionNumber))
        var eventBuffer = Data()
        let evAck = try await Self.readPacket(evt, buffer: &eventBuffer, queue: queue, timeout: 10)
        guard evAck.type == PTPIPPacketType.initEventAck.rawValue else {
            throw TransportError.handshakeFailed(tr("kênh sự kiện không mở được"))
        }
        startEventReader(evt, buffer: eventBuffer)
        watch(cmd)
        watch(evt)

        // As EOS Utility opens: device info, then OpenSession 0x41, both as transaction 0.
        transactionID = 0
        _ = try? await execute(PTPOperation(PTPOp.getDeviceInfo), sending: nil)
        transactionID = 0
        try await run(PTPOp.openSession, [0x41])
        connected = true
    }

    /// Reports the link as lost when either connection fails or loses its route.
    private func watch(_ c: NWConnection) {
        c.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed(let err):
                self?.linkLost("connection failed: \(err.localizedDescription)")
            case .waiting(let err):
                self?.linkLost("no route: \(err.localizedDescription)")
            case .cancelled:
                self?.linkLost("connection closed")
            default:
                break
            }
        }
    }

    private func linkLost(_ why: String) {
        guard connected, !closing, lostOnce.claim() else { return }
        DebugLog.note("Wi-Fi: link lost (\(why))")
        command?.cancel()
        event?.cancel()
        onLinkLost?()
    }

    /// The camera's name in Init_Command_Ack: GUID (16 bytes) after the connection number.
    private static func ackName(_ body: Data) -> String? {
        guard body.count > 20 else { return nil }
        var r = ByteReader(body.subdata(in: 20..<body.count))
        var units: [UInt16] = []
        while let u = r.readU16(), u != 0 { units.append(u) }
        return String(utf16CodeUnits: units, count: units.count)
    }

    /// Answers keep-alive probes on the event connection; Canon events come from GetEvent polling.
    private func startEventReader(_ c: NWConnection, buffer: Data) {
        let q = queue
        eventTask = Task.detached { [weak self] in
            var buf = buffer
            while !Task.isCancelled {
                guard let packet = try? await Self.readPacket(c, buffer: &buf, queue: q, timeout: nil) else {
                    self?.linkLost("event channel closed")
                    return
                }
                if packet.type == PTPIPPacketType.probeRequest.rawValue {
                    try? await Self.write(c, PTPIP.probeResponse())
                }
            }
        }
    }

    // MARK: Transactions

    func execute(_ op: PTPOperation, sending: Data?) async throws -> (response: PTPResponse, data: Data) {
        await lock.lock()
        do {
            let result = try await transact(op, sending: sending)
            await lock.unlock()
            if !DebugLog.isNoisy(op.code) || !result.response.isOK {
                DebugLog.note("wifi op \(DebugLog.hex(op.code)) params \(op.params.map { DebugLog.hex($0) }.joined(separator: ",")) -> \(DebugLog.hex(result.response.code)), \(result.data.count) bytes")
            }
            return result
        } catch {
            await lock.unlock()
            DebugLog.note("wifi op \(DebugLog.hex(op.code)) failed: \(error.localizedDescription)")
            if command != nil { linkLost("op \(DebugLog.hex(op.code)): \(error.localizedDescription)") }
            throw error
        }
    }

    private func transact(_ op: PTPOperation, sending: Data?) async throws -> (response: PTPResponse, data: Data) {
        guard let cmd = command else { throw TransportError.notConnected }
        let tid = transactionID
        transactionID &+= 1
        try await Self.write(cmd, PTPIP.operationRequest(op, transactionID: tid, sendsData: sending != nil))
        if let payload = sending {
            try await Self.write(cmd, PTPIP.startData(transactionID: tid, totalLength: UInt64(payload.count)))
            try await Self.write(cmd, PTPIP.endData(transactionID: tid, payload: payload))
        }
        var incoming = Data()
        while true {
            // 8 s without any byte means the camera is gone (a big RAW still streams steadily,
            // and events are polled several times a second, so a turned-off camera shows fast).
            let packet = try await readPacket(cmd, timeout: 8)
            switch PTPIPPacketType(rawValue: packet.type) {
            case .startData?:
                if let total = ByteReader(packet.body).u64(at: 4), total < 512 << 20 {
                    incoming.reserveCapacity(Int(total))
                }
            case .data?, .endData?:
                incoming.append(packet.body.dropFirst(4)) // transaction id
            case .operationResponse?:
                guard let resp = PTPIP.parseOperationResponse(packet.body) else { throw TransportError.badResponse }
                return (resp, incoming)
            case .probeRequest?:
                try await Self.write(cmd, PTPIP.probeResponse())
            default:
                continue
            }
        }
    }

    func close() {
        closing = true
        eventTask?.cancel()
        eventTask = nil
        if let cmd = command {
            // Best effort: lets the camera return to its waiting screen at once.
            let tid = transactionID
            cmd.send(content: PTPIP.operationRequest(PTPOperation(PTPOp.closeSession), transactionID: tid, sendsData: false),
                     completion: .contentProcessed { _ in cmd.cancel() })
        }
        event?.cancel()
        command = nil
        event = nil
    }

    // MARK: Network helpers

    private func readPacket(_ c: NWConnection, timeout: TimeInterval?) async throws -> PTPIP.Packet {
        try await Self.readPacket(c, buffer: &commandBuffer, queue: queue, timeout: timeout)
    }

    static func readPacket(_ c: NWConnection, buffer: inout Data, queue: DispatchQueue,
                           timeout: TimeInterval?) async throws -> PTPIP.Packet {
        while true {
            let (packets, _) = PTPIP.parsePackets(buffer)
            if let first = packets.first {
                buffer = Data(buffer.dropFirst(8 + first.body.count))
                return first
            }
            let chunk = try await receive(c, queue: queue, timeout: timeout)
            if chunk.isEmpty { throw TransportError.notConnected }
            buffer.append(chunk)
        }
    }

    static func open(_ c: NWConnection, queue: DispatchQueue, timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce()
            queue.asyncAfter(deadline: .now() + timeout) {
                if once.claim() { c.cancel(); cont.resume(throwing: TransportError.timeout) }
            }
            c.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() { cont.resume() }
                case .failed(let err):
                    if once.claim() { cont.resume(throwing: err) }
                case .waiting(let err):
                    // No route yet (for example local network permission pending): keep waiting
                    // until the timeout, but log why.
                    DebugLog.note("Wi-Fi: waiting to reach \(c.endpoint): \(err.localizedDescription)")
                case .cancelled:
                    if once.claim() { cont.resume(throwing: TransportError.notConnected) }
                default:
                    break
                }
            }
            c.start(queue: queue)
        }
    }

    /// One send. Times out (and cancels the connection) when the camera stops taking data,
    /// which is what happens when it is turned off without closing the connection.
    static func write(_ c: NWConnection, _ data: Data, timeout: TimeInterval = 8) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if once.claim() { c.cancel(); cont.resume(throwing: TransportError.timeout) }
            }
            c.send(content: data, completion: .contentProcessed { error in
                guard once.claim() else { return }
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    /// One read. Returns empty data when the peer closed. With a timeout, the connection is
    /// cancelled when nothing arrives in time (a stalled link cannot be resumed anyway).
    static func receive(_ c: NWConnection, queue: DispatchQueue, timeout: TimeInterval?) async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            let once = ResumeOnce()
            if let timeout {
                queue.asyncAfter(deadline: .now() + timeout) {
                    if once.claim() { c.cancel(); cont.resume(throwing: TransportError.timeout) }
                }
            }
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
                guard once.claim() else { return }
                if let error {
                    cont.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    cont.resume(returning: data)
                } else if isComplete {
                    cont.resume(returning: Data())
                } else {
                    cont.resume(returning: Data())
                }
            }
        }
    }
}

/// Lets exactly one of several callbacks resume a continuation.
final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// Finds a Canon camera in EOS Utility mode on the phone's Wi-Fi without multicast.
enum WiFiFinder {
    /// IPv4 address of the Wi-Fi interface (en0), if the phone has joined a network.
    static func localIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var result: String?
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            guard let addr = iface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  String(cString: iface.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                result = String(cString: host)
            }
        }
        return result
    }

    /// Tries the UPnP description port (49152) on every address of the subnet, a batch at a time,
    /// and returns the first camera that describes itself as being in EOS Utility mode.
    /// Port 49152 is used rather than 15740 so the scan never touches the pairing port.
    static func find(near ip: String, preferring saved: String?,
                     progress: @escaping (Int, Int) -> Void) async -> (host: String, description: CanonUPnP.Description)? {
        var candidates = SubnetProbe.candidates(forLocalIPv4: ip)
        if let saved, let i = candidates.firstIndex(of: saved) {
            candidates.remove(at: i)
            candidates.insert(saved, at: 0)
        }
        let batch = 32
        var index = 0
        var other: (String, CanonUPnP.Description)?
        while index < candidates.count {
            let slice = Array(candidates[index..<min(index + batch, candidates.count)])
            index += batch
            progress(min(index, candidates.count), candidates.count)
            let hits = await withTaskGroup(of: (String, CanonUPnP.Description)?.self) { group in
                for host in slice {
                    group.addTask { (try? await PTPIPTransport.fetchDescription(host: host, timeout: 1.2)).map { (host, $0) } }
                }
                var found: [(String, CanonUPnP.Description)] = []
                for await r in group { if let r { found.append(r) } }
                return found
            }
            if let hit = hits.first(where: { $0.1.mode == .eosUtility }) {
                return (hit.0, hit.1)
            }
            if other == nil, let first = hits.first { other = first }
        }
        if let other {
            DebugLog.note("Wi-Fi: found \(other.0) but not in EOS Utility mode (\(other.1.mode))")
            return (other.0, other.1)
        }
        return nil
    }
}
