import Foundation

/// PTP over IP (CIPA DC-005) packet encoding, used by the Wi-Fi transport.
/// Canon cameras in their "Remote control (EOS Utility)" Wi-Fi mode speak PTP/IP on TCP 15740.
/// Before the first Init_Command_Request the camera must have been "discovered" the way EOS Utility
/// does it (SSDP search, then GET of its UPnP description on port 49152), or it drops the request.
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

public extension PTPIP {
    /// Reason in an Init_Fail packet (0 if none).
    static func initFailReason(_ body: Data) -> UInt32 {
        ByteReader(body).u32(at: 0) ?? 0
    }

    /// ProbeResponse answering the camera's keep-alive ProbeRequest on either connection.
    static func probeResponse() -> Data {
        frame(.probeResponse, Data())
    }
}

/// What EOS Utility does before it pairs with a Canon camera on Wi-Fi.
public enum CanonUPnP {
    public static let ssdpPort: UInt16 = 1900
    public static let descriptionPort: UInt16 = 49152
    public static let descriptionPath = "/upnp/CameraDevDesc.xml"
    public static let eosUtilityService = "urn:schemas-canon-com:service:ICPO-WFTEOSSystemService:1"

    /// SSDP M-SEARCH for Canon cameras in EOS Utility mode. The app sends it straight to the camera
    /// (unicast), because sending to the multicast group needs an Apple entitlement.
    public static func searchRequest(mx: Int = 1) -> String {
        "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: \(mx)\r\n"
            + "ST: \(eosUtilityService)\r\n\r\n"
    }

    public static func descriptionRequest(host: String) -> String {
        "GET \(descriptionPath) HTTP/1.1\r\nUser-Agent: wsCDeviceDetector\r\nHost: \(host):\(descriptionPort)\r\n"
            + "Cache-Control: no-cache\r\nConnection: close\r\n\r\n"
    }

    /// The camera keeps the HTTP connection open in some modes, so stop reading at </root>.
    public static func descriptionComplete(_ data: Data) -> Bool {
        data.range(of: Data("</root>".utf8)) != nil
    }

    public enum Mode: Equatable {
        /// "Remote control (EOS Utility)": PTP/IP on 15740.
        case eosUtility
        /// Canon's Camera Control API (needs Canon's activation; not used by this app).
        case ccapi
        /// Answered, but neither (smartphone or another Wi-Fi function).
        case other
    }

    public struct Description: Equatable {
        public var mode: Mode
        public var friendlyName: String?
        public var modelName: String?
        public var serial: String?
    }

    public static func parseDescription(_ data: Data) -> Description {
        let text = String(decoding: data, as: UTF8.self)
        func tag(_ name: String) -> String? {
            guard let open = text.range(of: "<\(name)>"),
                  let close = text.range(of: "</\(name)>", range: open.upperBound..<text.endIndex) else { return nil }
            let value = text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        let mode: Mode
        if text.contains("ICPO-WFTEOSSystemService") {
            mode = .eosUtility
        } else if text.contains("X_accessURL") {
            mode = .ccapi
        } else {
            mode = .other
        }
        return Description(mode: mode, friendlyName: tag("friendlyName"), modelName: tag("modelName"),
                           serial: tag("serialNumber"))
    }
}

/// Candidate addresses on the phone's Wi-Fi subnet.
public enum SubnetProbe {
    /// For "192.168.1.5" returns 192.168.1.1, .2 ... .254 without .5 itself, low addresses first,
    /// because a camera acting as access point usually takes one of them.
    public static func candidates(forLocalIPv4 ip: String) -> [String] {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return [] }
        let prefix = "\(parts[0]).\(parts[1]).\(parts[2])."
        return (1...254).filter { $0 != parts[3] }.map { prefix + String($0) }
    }
}
