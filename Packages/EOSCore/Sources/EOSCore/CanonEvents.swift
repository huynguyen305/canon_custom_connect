import Foundation

public enum CapturedFileKind: Int, Comparable {
    case jpeg = 0
    case heif = 1
    case raw = 2
    case video = 3
    case other = 4

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public static func classify(name: String?, format: UInt16?) -> CapturedFileKind {
        if let ext = name?.split(separator: ".").last?.lowercased() {
            switch ext {
            case "jpg", "jpeg": return .jpeg
            case "hif", "heic", "heif": return .heif
            case "cr3", "cr2", "crw": return .raw
            case "mp4", "mov": return .video
            default: break
            }
        }
        switch format {
        case ObjectFormat.jpeg?: return .jpeg
        case ObjectFormat.canonCR2?, ObjectFormat.canonCR3?: return .raw
        case ObjectFormat.canonMOV?, ObjectFormat.canonMP4?: return .video
        default: return .other
        }
    }
}

public struct CanonObjectRef: Equatable, Hashable {
    public var handle: UInt32
    public var storageID: UInt32
    public var format: UInt16
    public var size: UInt64
    public var name: String
    /// true when the camera asked the host to pull it (capture-to-host); the host must
    /// answer with TransferComplete after downloading.
    public var requiresTransferComplete: Bool

    public var kind: CapturedFileKind { CapturedFileKind.classify(name: name, format: format) }

    public init(handle: UInt32, storageID: UInt32, format: UInt16, size: UInt64, name: String, requiresTransferComplete: Bool) {
        self.handle = handle
        self.storageID = storageID
        self.format = format
        self.size = size
        self.name = name
        self.requiresTransferComplete = requiresTransferComplete
    }
}

public enum CanonEventRecord: Equatable {
    case objectAdded(CanonObjectRef)
    case requestTransfer(CanonObjectRef)
    case objectRemoved(handle: UInt32)
    case propertyChanged(prop: UInt32, value: UInt32)
    case availableListChanged(prop: UInt32, values: [UInt32])
    case cameraStatusChanged(UInt32)
    case willSoonShutdown
    case unknown(type: UInt32, size: Int)
}

/// Parses the payload returned by Canon EOS GetEvent (0x9116).
///
/// Payload is a sequence of records: UInt32 size, UInt32 type, then type-specific data.
/// A record of size 8 and type 0 terminates the list.
/// Offsets below follow libgphoto2 `ptp_unpack_CANON_changes` (PTP_ece_* constants).
public enum CanonEventParser {
    public static func parse(_ payload: Data) -> [CanonEventRecord] {
        let r = ByteReader(payload)
        var out: [CanonEventRecord] = []
        var pos = 0
        while pos + 8 <= r.data.count {
            guard let size32 = r.u32(at: pos), let type = r.u32(at: pos + 4) else { break }
            let size = Int(size32)
            if size < 8 || type == 0 { break }
            if pos + size > r.data.count { break }
            let rec = ByteReader(r.data.subdata(in: pos..<(pos + size)))
            out.append(parseRecord(type: type, rec))
            pos += size
        }
        return out
    }

    static func parseRecord(type: UInt32, _ rec: ByteReader) -> CanonEventRecord {
        let size = rec.data.count
        switch type {
        case CanonEvent.objectAddedEx:
            // 8 handle, 0x0c storage, 0x10 format(u16), 0x1c size, 0x20 parent, 0x28 name
            guard let h = rec.u32(at: 8) else { return .unknown(type: type, size: size) }
            return .objectAdded(CanonObjectRef(
                handle: h,
                storageID: rec.u32(at: 0x0c) ?? 0,
                format: rec.u16(at: 0x10) ?? 0,
                size: UInt64(rec.u32(at: 0x1c) ?? 0),
                name: rec.cString(at: 0x28) ?? "",
                requiresTransferComplete: false))
        case CanonEvent.objectAddedEx64:
            // Assumed: same as above but 64-bit size at 0x1c and name shifted by 4.
            guard let h = rec.u32(at: 8) else { return .unknown(type: type, size: size) }
            return .objectAdded(CanonObjectRef(
                handle: h,
                storageID: rec.u32(at: 0x0c) ?? 0,
                format: rec.u16(at: 0x10) ?? 0,
                size: rec.u64(at: 0x1c) ?? 0,
                name: rec.cString(at: 0x2c) ?? "",
                requiresTransferComplete: false))
        case CanonEvent.requestObjectTransfer:
            // 8 handle, 0x0c format(u16), 0x14 size, 0x1c name
            guard let h = rec.u32(at: 8) else { return .unknown(type: type, size: size) }
            return .requestTransfer(CanonObjectRef(
                handle: h,
                storageID: 0,
                format: rec.u16(at: 0x0c) ?? 0,
                size: UInt64(rec.u32(at: 0x14) ?? 0),
                name: rec.cString(at: 0x1c) ?? "",
                requiresTransferComplete: true))
        case CanonEvent.requestObjectTransferEx64:
            guard let h = rec.u32(at: 8) else { return .unknown(type: type, size: size) }
            return .requestTransfer(CanonObjectRef(
                handle: h,
                storageID: 0,
                format: rec.u16(at: 0x0c) ?? 0,
                size: rec.u64(at: 0x14) ?? 0,
                name: rec.cString(at: 0x20) ?? "",
                requiresTransferComplete: true))
        case CanonEvent.objectRemoved:
            return .objectRemoved(handle: rec.u32(at: 8) ?? 0)
        case CanonEvent.propValueChanged:
            guard let p = rec.u32(at: 8) else { return .unknown(type: type, size: size) }
            return .propertyChanged(prop: p, value: rec.u32(at: 12) ?? 0)
        case CanonEvent.availListChanged:
            // 8 prop, 0x0c datatype, 0x10 count, 0x14 values (u32 each)
            guard let p = rec.u32(at: 8), let count = rec.u32(at: 0x10) else {
                return .unknown(type: type, size: size)
            }
            var values: [UInt32] = []
            var vpos = 0x14
            for _ in 0..<min(Int(count), 512) {
                guard let v = rec.u32(at: vpos) else { break }
                values.append(v)
                vpos += 4
            }
            return .availableListChanged(prop: p, values: values)
        case CanonEvent.cameraStatusChanged:
            return .cameraStatusChanged(rec.u32(at: 8) ?? 0)
        case CanonEvent.willSoonShutdown:
            return .willSoonShutdown
        default:
            return .unknown(type: type, size: size)
        }
    }
}

/// Orders downloads so JPEG/HEIF previews land on the phone before the RAW of the same shot.
public struct TransferQueue {
    private var items: [CanonObjectRef] = []
    private var seen: Set<UInt32> = []

    public init() {}

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    public mutating func enqueue(_ ref: CanonObjectRef) {
        guard !seen.contains(ref.handle) else {
            // Upgrade an existing entry if the camera now asks for an explicit transfer.
            if ref.requiresTransferComplete, let i = items.firstIndex(where: { $0.handle == ref.handle }) {
                items[i].requiresTransferComplete = true
            }
            return
        }
        seen.insert(ref.handle)
        items.append(ref)
        // Stable sort: by kind (JPEG < HEIF < RAW < video), keep arrival order within a kind.
        items = items.enumerated()
            .sorted { a, b in a.element.kind == b.element.kind ? a.offset < b.offset : a.element.kind < b.element.kind }
            .map { $0.element }
    }

    public mutating func dequeue() -> CanonObjectRef? {
        items.isEmpty ? nil : items.removeFirst()
    }
}
