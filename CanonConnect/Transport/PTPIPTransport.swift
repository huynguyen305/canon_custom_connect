import Foundation
import Network
import EOSCore

/// EXPERIMENTAL Wi-Fi transport: PTP over IP (CIPA DC-005) on TCP port 15740.
///
/// Canon bodies accept PTP/IP in the camera's "EOS Utility" Wi-Fi mode, but only from a host
/// that was paired before. Canon's pairing step is not public and is NOT implemented here,
/// so this transport is expected to work only if the camera already accepts this phone.
/// The official alternative, CCAPI, needs Canon's activation (see README).
final class PTPIPTransport: PTPTransport {
    let host: String
    let kind: TransportKind = .wifi
    private var command: NWConnection?
    private var event: NWConnection?
    private var commandBuffer = Data()
    private var eventBuffer = Data()
    private let lock = AsyncLock()
    private var transactionID: UInt32 = 0
    private let queue = DispatchQueue(label: "ptpip")

    init(host: String) {
        self.host = host
    }

    var displayName: String { "Canon EOS (\(host))" }

    static var hostGUID: [UInt8] {
        let key = "ptpip.guid"
        if let saved = UserDefaults.standard.data(forKey: key), saved.count == 16 {
            return [UInt8](saved)
        }
        let uuid = UUID().uuid
        let bytes = [uuid.0, uuid.1, uuid.2, uuid.3, uuid.4, uuid.5, uuid.6, uuid.7,
                     uuid.8, uuid.9, uuid.10, uuid.11, uuid.12, uuid.13, uuid.14, uuid.15]
        UserDefaults.standard.set(Data(bytes), forKey: key)
        return bytes
    }

    func connect(friendlyName: String) async throws {
        guard let port = NWEndpoint.Port(rawValue: PTPIP.port) else { throw TransportError.notConnected }
        let cmd = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        try await open(cmd)
        command = cmd
        try await write(cmd, PTPIP.initCommandRequest(guid: Self.hostGUID, name: friendlyName))
        let ack = try await readPacket(cmd, buffer: &commandBuffer)
        guard ack.type == PTPIPPacketType.initCommandAck.rawValue,
              let connectionNumber = ByteReader(ack.body).u32(at: 0) else {
            throw TransportError.handshakeFailed(ack.type == PTPIPPacketType.initFail.rawValue
                ? "máy ảnh từ chối (có thể cần ghép cặp trước)" : "gói trả lời không đúng")
        }

        let evt = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        try await open(evt)
        event = evt
        try await write(evt, PTPIP.initEventRequest(connectionNumber: connectionNumber))
        let evAck = try await readPacket(evt, buffer: &eventBuffer)
        guard evAck.type == PTPIPPacketType.initEventAck.rawValue else {
            throw TransportError.handshakeFailed("kênh sự kiện không mở được")
        }
        try await run(PTPOp.openSession, [1])
    }

    func execute(_ op: PTPOperation, sending: Data?) async throws -> (response: PTPResponse, data: Data) {
        await lock.lock()
        do {
            let result = try await transact(op, sending: sending)
            await lock.unlock()
            return result
        } catch {
            await lock.unlock()
            throw error
        }
    }

    private func transact(_ op: PTPOperation, sending: Data?) async throws -> (response: PTPResponse, data: Data) {
        guard let cmd = command else { throw TransportError.notConnected }
        let tid = transactionID
        transactionID &+= 1
        try await write(cmd, PTPIP.operationRequest(op, transactionID: tid, sendsData: sending != nil))
        if let payload = sending {
            try await write(cmd, PTPIP.startData(transactionID: tid, totalLength: UInt64(payload.count)))
            try await write(cmd, PTPIP.endData(transactionID: tid, payload: payload))
        }
        var incoming = Data()
        while true {
            let packet = try await readPacket(cmd, buffer: &commandBuffer)
            switch PTPIPPacketType(rawValue: packet.type) {
            case .startData?:
                continue
            case .data?, .endData?:
                incoming.append(packet.body.dropFirst(4)) // skip transaction id
            case .operationResponse?:
                guard let resp = PTPIP.parseOperationResponse(packet.body) else { throw TransportError.badResponse }
                return (resp, incoming)
            default:
                continue
            }
        }
    }

    func close() {
        command?.cancel()
        event?.cancel()
        command = nil
        event = nil
    }

    // MARK: Network helpers

    private func open(_ c: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var resumed = false
            c.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    cont.resume()
                case .failed(let err):
                    resumed = true
                    cont.resume(throwing: err)
                case .cancelled:
                    resumed = true
                    cont.resume(throwing: TransportError.notConnected)
                default:
                    break
                }
            }
            c.start(queue: queue)
        }
    }

    private func write(_ c: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            c.send(content: data, completion: .contentProcessed { error in
                if let error = error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    private func receive(_ c: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
                if let error = error {
                    cont.resume(throwing: error)
                } else if let data = data, !data.isEmpty {
                    cont.resume(returning: data)
                } else if isComplete {
                    cont.resume(throwing: TransportError.notConnected)
                } else {
                    cont.resume(returning: Data())
                }
            }
        }
    }

    private func readPacket(_ c: NWConnection, buffer: inout Data) async throws -> PTPIP.Packet {
        while true {
            let (packets, consumed) = PTPIP.parsePackets(buffer)
            if let first = packets.first {
                // Consume only the first packet; keep the rest buffered.
                let firstLength = 8 + first.body.count
                buffer = Data(buffer.dropFirst(min(firstLength, consumed)))
                return first
            }
            buffer.append(try await receive(c))
        }
    }
}
