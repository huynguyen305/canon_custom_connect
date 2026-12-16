import Foundation

/// PTP (ISO 15740) generic container types for USB transport.
public enum PTPContainerType: UInt16 {
    case command = 1
    case data = 2
    case response = 3
    case event = 4
}

public enum PTPResponseCode: UInt16 {
    case ok = 0x2001
    case generalError = 0x2002
    case sessionNotOpen = 0x2003
    case invalidTransactionID = 0x2004
    case operationNotSupported = 0x2005
    case parameterNotSupported = 0x2006
    case incompleteTransfer = 0x2007
    case deviceBusy = 0x2019
    case invalidObjectHandle = 0x2009
    case accessDenied = 0x200F
    case storeNotAvailable = 0x2013
    case sessionAlreadyOpen = 0x201E
    // Canon vendor responses (libgphoto2 ptp.h)
    case canonNotReady = 0xA102
    case canonBatteryLow = 0xA101
}

public struct PTPOperation: Equatable {
    public var code: UInt16
    public var params: [UInt32]

    public init(_ code: UInt16, _ params: [UInt32] = []) {
        precondition(params.count <= 5, "PTP allows at most 5 parameters")
        self.code = code
        self.params = params
    }
}

public struct PTPResponse: Equatable {
    public var code: UInt16
    public var transactionID: UInt32
    public var params: [UInt32]

    public init(code: UInt16, transactionID: UInt32 = 0, params: [UInt32] = []) {
        self.code = code
        self.transactionID = transactionID
        self.params = params
    }

    public var isOK: Bool { code == PTPResponseCode.ok.rawValue }
    public var isBusy: Bool {
        code == PTPResponseCode.deviceBusy.rawValue || code == PTPResponseCode.canonNotReady.rawValue
    }
}

public enum PTPContainer {
    /// Builds a USB command container: length, type=1, code, transaction id, params.
    public static func command(_ op: PTPOperation, transactionID: UInt32) -> Data {
        var w = ByteWriter()
        w.u32(UInt32(12 + 4 * op.params.count))
        w.u16(PTPContainerType.command.rawValue)
        w.u16(op.code)
        w.u32(transactionID)
        op.params.forEach { w.u32($0) }
        return w.data
    }

    /// Parses a USB response container. Returns nil if the bytes are not a response container.
    public static func parseResponse(_ data: Data) -> PTPResponse? {
        let r = ByteReader(data)
        guard let length = r.u32(at: 0), let type = r.u16(at: 4), let code = r.u16(at: 6),
              let tid = r.u32(at: 8) else { return nil }
        guard type == PTPContainerType.response.rawValue else { return nil }
        let end = min(Int(length), data.count)
        var params: [UInt32] = []
        var pos = 12
        while pos + 4 <= end {
            if let p = r.u32(at: pos) { params.append(p) }
            pos += 4
        }
        return PTPResponse(code: code, transactionID: tid, params: params)
    }

    /// Some stacks hand back the data phase with its 12-byte container header still attached.
    /// Strip it when present, otherwise return the bytes untouched.
    public static func stripDataHeader(_ data: Data, expectedCode: UInt16) -> Data {
        let r = ByteReader(data)
        guard data.count >= 12, let length = r.u32(at: 0), let type = r.u16(at: 4),
              let code = r.u16(at: 6) else { return data }
        if type == PTPContainerType.data.rawValue, code == expectedCode, Int(length) == data.count {
            return Data(data.dropFirst(12))
        }
        return data
    }
}
