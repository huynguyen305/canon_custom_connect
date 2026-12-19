import Foundation

/// Standard PTP ObjectInfo dataset (ISO 15740, GetObjectInfo 0x1008).
public struct PTPObjectInfo: Equatable {
    public var storageID: UInt32
    public var format: UInt16
    public var size: UInt32
    public var thumbSize: UInt32
    public var imageWidth: UInt32
    public var imageHeight: UInt32
    public var parent: UInt32
    public var filename: String
    /// From the CaptureDate string ("YYYYMMDDThhmmss"), read as the camera's local time.
    public var captureDate: Date?

    /// Folders are associations (format 0x3001).
    public var isFolder: Bool { format == 0x3001 }

    public static func parse(_ data: Data) -> PTPObjectInfo? {
        let r = ByteReader(data)
        guard let storage = r.u32(at: 0), let format = r.u16(at: 4), let size = r.u32(at: 8),
              let thumb = r.u32(at: 14), let w = r.u32(at: 26), let h = r.u32(at: 30),
              let parent = r.u32(at: 38) else { return nil }
        var s = ByteReader(data, offset: 52)
        let name = s.readPTPString() ?? ""
        let date = s.readPTPString().flatMap(parseDate)
        return PTPObjectInfo(storageID: storage, format: format, size: size, thumbSize: thumb,
                             imageWidth: w, imageHeight: h, parent: parent, filename: name, captureDate: date)
    }

    public static func parseDate(_ text: String) -> Date? {
        guard text.count >= 15 else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        return f.date(from: String(text.prefix(15)))
    }

    /// A PTP array of UInt32 (count, then values), as GetStorageIDs and GetObjectHandles return.
    public static func uint32Array(_ data: Data) -> [UInt32] {
        let r = ByteReader(data)
        guard let n = r.u32(at: 0), n < 1_000_000 else { return [] }
        return (0..<Int(n)).compactMap { r.u32(at: 4 + $0 * 4) }
    }
}

/// Finds JPEG pictures embedded in a file (for example the preview inside a CR3),
/// so a RAW can be shown without downloading all of it.
public enum EmbeddedJPEG {
    /// The largest complete JPEG (FFD8 FFxx ... FFD9) found in `data`, if any.
    public static func largest(in data: Data, minimumBytes: Int = 4096) -> Data? {
        let bytes = [UInt8](data)
        var best: Range<Int>?
        var i = 0
        let n = bytes.count
        while i + 3 < n {
            if bytes[i] == 0xFF, bytes[i + 1] == 0xD8, bytes[i + 2] == 0xFF {
                if let end = endOfJPEG(bytes, from: i + 2) {
                    let range = i..<end
                    if range.count >= minimumBytes, range.count > (best?.count ?? 0) { best = range }
                    i = end
                    continue
                }
            }
            i += 1
        }
        return best.map { Data(bytes[$0]) }
    }

    /// Walks JPEG segments from the first marker after SOI; after SOS, scans entropy data for EOI.
    static func endOfJPEG(_ b: [UInt8], from start: Int) -> Int? {
        var p = start
        let n = b.count
        while p + 1 < n {
            guard b[p] == 0xFF else { return nil }
            let marker = b[p + 1]
            if marker == 0xD9 { return p + 2 }
            if marker == 0xFF { p += 1; continue }
            if (0xD0...0xD7).contains(marker) || marker == 0x01 { p += 2; continue }
            guard p + 3 < n else { return nil }
            let len = Int(b[p + 2]) << 8 | Int(b[p + 3])
            guard len >= 2 else { return nil }
            p += 2 + len
            if marker == 0xDA {
                // Entropy-coded data: FF00 and restart markers are part of it.
                while p + 1 < n {
                    if b[p] == 0xFF, b[p + 1] != 0x00, !(0xD0...0xD7).contains(b[p + 1]) { break }
                    p += 1
                }
            }
        }
        return nil
    }
}
