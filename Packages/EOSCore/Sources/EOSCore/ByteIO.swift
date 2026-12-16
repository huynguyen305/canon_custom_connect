import Foundation

/// Little-endian reader used for PTP payloads (USB and PTP/IP are both little endian).
public struct ByteReader {
    public let data: Data
    public private(set) var offset: Int

    public init(_ data: Data, offset: Int = 0) {
        // Re-base so integer indexing always starts at 0, whatever slice we were given.
        self.data = Data(data)
        self.offset = offset
    }

    public var remaining: Int { data.count - offset }

    public func u8(at pos: Int) -> UInt8? {
        guard pos >= 0, pos < data.count else { return nil }
        return data[pos]
    }

    public func u16(at pos: Int) -> UInt16? {
        guard pos >= 0, pos + 2 <= data.count else { return nil }
        return UInt16(data[pos]) | (UInt16(data[pos + 1]) << 8)
    }

    public func u32(at pos: Int) -> UInt32? {
        guard pos >= 0, pos + 4 <= data.count else { return nil }
        var v: UInt32 = 0
        for i in 0..<4 { v |= UInt32(data[pos + i]) << (8 * UInt32(i)) }
        return v
    }

    public func u64(at pos: Int) -> UInt64? {
        guard pos >= 0, pos + 8 <= data.count else { return nil }
        var v: UInt64 = 0
        for i in 0..<8 { v |= UInt64(data[pos + i]) << (8 * UInt64(i)) }
        return v
    }

    /// Reads a NUL-terminated ASCII/UTF-8 string starting at `pos` (Canon event file names).
    public func cString(at pos: Int, maxLength: Int = 256) -> String? {
        guard pos >= 0, pos < data.count else { return nil }
        var bytes: [UInt8] = []
        var i = pos
        while i < data.count, bytes.count < maxLength {
            let b = data[i]
            if b == 0 { break }
            bytes.append(b)
            i += 1
        }
        return String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .ascii)
    }

    public mutating func readU8() -> UInt8? { defer { offset += 1 }; return u8(at: offset) }
    public mutating func readU16() -> UInt16? { defer { offset += 2 }; return u16(at: offset) }
    public mutating func readU32() -> UInt32? { defer { offset += 4 }; return u32(at: offset) }
    public mutating func readU64() -> UInt64? { defer { offset += 8 }; return u64(at: offset) }

    /// PTP string: UInt8 count of UTF-16 code units (including the terminating NUL), then UTF-16LE.
    public mutating func readPTPString() -> String? {
        guard let count = readU8() else { return nil }
        if count == 0 { return "" }
        var units: [UInt16] = []
        for _ in 0..<Int(count) {
            guard let u = readU16() else { return nil }
            units.append(u)
        }
        if units.last == 0 { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }
}

public struct ByteWriter {
    public private(set) var data = Data()
    public init() {}

    public mutating func u8(_ v: UInt8) { data.append(v) }
    public mutating func u16(_ v: UInt16) {
        data.append(UInt8(v & 0xff)); data.append(UInt8(v >> 8))
    }
    public mutating func u32(_ v: UInt32) {
        for i in 0..<4 { data.append(UInt8((v >> (8 * UInt32(i))) & 0xff)) }
    }
    public mutating func u64(_ v: UInt64) {
        for i in 0..<8 { data.append(UInt8((v >> (8 * UInt64(i))) & 0xff)) }
    }
    public mutating func bytes(_ d: Data) { data.append(d) }

    /// UTF-16LE string with a terminating NUL (PTP/IP friendly name).
    public mutating func utf16NullTerminated(_ s: String) {
        for unit in s.utf16 { u16(unit) }
        u16(0)
    }
}
