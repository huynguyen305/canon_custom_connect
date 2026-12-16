import Foundation

/// PTP over IP (CIPA DC-005) packet encoding. Used by the experimental Wi-Fi transport.
/// Canon cameras in "EOS Utility" Wi-Fi mode speak PTP/IP on TCP port 15740 after pairing.
public enum PTPIPPacketType: UInt32 {
    case initCommandRequest = 1
    case initCommandAck = 2
    case initEventRequest = 3
    case initEventAck = 4
    case initFail = 5
    case operationRequest = 6
    case operationResponse = 7
    case event = 8
    case startData = 9
    case data = 10
    case cancel = 11
    case endData = 12
    case probeRequest = 13
    case probeResponse = 14
}

public enum PTPIP {
    public static let port: UInt16 = 15740

    public static func initCommandRequest(guid: [UInt8], name: String) -> Data {
        precondition(guid.count == 16)
        var body = ByteWriter()
        body.bytes(Data(guid))
        body.utf16NullTerminated(name)
        body.u32(0x0001_0000) // protocol version 1.0
        return frame(.initCommandRequest, body.data)
    }

    public static func initEventRequest(connectionNumber: UInt32) -> Data {
        var body = ByteWriter()
        body.u32(connectionNumber)
        return frame(.initEventRequest, body.data)
    }

    /// dataPhase: 1 = no data or data from camera, 2 = data to camera.
    public static func operationRequest(_ op: PTPOperation, transactionID: UInt32, sendsData: Bool) -> Data {
        var body = ByteWriter()
        body.u32(sendsData ? 2 : 1)
        body.u16(op.code)
        body.u32(transactionID)
        op.params.forEach { body.u32($0) }
        return frame(.operationRequest, body.data)
    }

    public static func startData(transactionID: UInt32, totalLength: UInt64) -> Data {
        var body = ByteWriter()
        body.u32(transactionID)
        body.u64(totalLength)
        return frame(.startData, body.data)
    }

    public static func endData(transactionID: UInt32, payload: Data) -> Data {
        var body = ByteWriter()
        body.u32(transactionID)
        body.bytes(payload)
        return frame(.endData, body.data)
    }

    static func frame(_ type: PTPIPPacketType, _ body: Data) -> Data {
        var w = ByteWriter()
        w.u32(UInt32(8 + body.count))
        w.u32(type.rawValue)
        w.bytes(body)
        return w.data
    }

    public struct Packet: Equatable {
        public var type: UInt32
        public var body: Data
    }

    /// Splits a byte stream into complete packets. Returns packets and the number of bytes consumed.
    public static func parsePackets(_ buffer: Data) -> (packets: [Packet], consumed: Int) {
        let r = ByteReader(buffer)
        var pos = 0
        var out: [Packet] = []
        while pos + 8 <= r.data.count {
            guard let len = r.u32(at: pos), let type = r.u32(at: pos + 4), len >= 8 else { break }
            let end = pos + Int(len)
            if end > r.data.count { break }
            out.append(Packet(type: type, body: r.data.subdata(in: (pos + 8)..<end)))
            pos = end
        }
        return (out, pos)
    }

    public static func parseOperationResponse(_ body: Data) -> PTPResponse? {
        let r = ByteReader(body)
        guard let code = r.u16(at: 0), let tid = r.u32(at: 2) else { return nil }
        var params: [UInt32] = []
        var pos = 6
        while let p = r.u32(at: pos), params.count < 5 { params.append(p); pos += 4 }
        return PTPResponse(code: code, transactionID: tid, params: params)
    }
}
