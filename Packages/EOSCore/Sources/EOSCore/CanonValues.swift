import Foundation

/// Human labels for Canon-encoded exposure values (tables after libgphoto2's config.c).
/// The camera tells us which values are allowed through AvailListChanged events,
/// so these tables are only used to label them.
public enum CanonValues {
    public static let aperture: [UInt32: String] = [
        0x08: "f/1.0", 0x0b: "f/1.1", 0x0c: "f/1.2", 0x0d: "f/1.2", 0x10: "f/1.4", 0x13: "f/1.6",
        0x14: "f/1.8", 0x15: "f/1.8", 0x18: "f/2.0", 0x1b: "f/2.2", 0x1c: "f/2.5", 0x1d: "f/2.5",
        0x20: "f/2.8", 0x23: "f/3.2", 0x24: "f/3.5", 0x25: "f/3.5", 0x28: "f/4.0", 0x2b: "f/4.5",
        0x2c: "f/4.5", 0x2d: "f/5.0", 0x30: "f/5.6", 0x33: "f/6.3", 0x34: "f/6.7", 0x35: "f/7.1",
        0x38: "f/8.0", 0x3b: "f/9.0", 0x3c: "f/9.5", 0x3d: "f/10", 0x40: "f/11", 0x43: "f/13",
        0x44: "f/13", 0x45: "f/14", 0x48: "f/16", 0x4b: "f/18", 0x4c: "f/19", 0x4d: "f/20",
        0x50: "f/22", 0x53: "f/25", 0x54: "f/27", 0x55: "f/29", 0x58: "f/32", 0x5b: "f/36",
        0x5c: "f/38", 0x5d: "f/40", 0x60: "f/45", 0x63: "f/51", 0x64: "f/54", 0x65: "f/57",
        0x68: "f/64", 0x6b: "f/72", 0x6c: "f/76", 0x6d: "f/80", 0x70: "f/91",
    ]

    public static let shutter: [UInt32: String] = [
        0x0c: "Bulb", 0x10: "30\"", 0x13: "25\"", 0x14: "20\"", 0x15: "20\"", 0x18: "15\"",
        0x1b: "13\"", 0x1c: "10\"", 0x1d: "10\"", 0x20: "8\"", 0x23: "6\"", 0x24: "6\"",
        0x25: "5\"", 0x28: "4\"", 0x2b: "3.2\"", 0x2c: "3\"", 0x2d: "2.5\"", 0x30: "2\"",
        0x33: "1.6\"", 0x34: "1.5\"", 0x35: "1.3\"", 0x38: "1\"", 0x3b: "0.8\"", 0x3c: "0.7\"",
        0x3d: "0.6\"", 0x40: "0.5\"", 0x43: "0.4\"", 0x44: "0.3\"", 0x45: "0.3\"", 0x48: "1/4",
        0x4b: "1/5", 0x4c: "1/6", 0x4d: "1/6", 0x50: "1/8", 0x53: "1/10", 0x54: "1/10",
        0x55: "1/13", 0x58: "1/15", 0x5b: "1/20", 0x5c: "1/20", 0x5d: "1/25", 0x60: "1/30",
        0x63: "1/40", 0x64: "1/45", 0x65: "1/50", 0x68: "1/60", 0x6b: "1/80", 0x6c: "1/90",
        0x6d: "1/100", 0x70: "1/125", 0x73: "1/160", 0x74: "1/180", 0x75: "1/200", 0x78: "1/250",
        0x7b: "1/320", 0x7c: "1/350", 0x7d: "1/400", 0x80: "1/500", 0x83: "1/640", 0x84: "1/750",
        0x85: "1/800", 0x88: "1/1000", 0x8b: "1/1250", 0x8c: "1/1500", 0x8d: "1/1600",
        0x90: "1/2000", 0x93: "1/2500", 0x94: "1/3000", 0x95: "1/3200", 0x98: "1/4000",
        0x9b: "1/5000", 0x9c: "1/6000", 0x9d: "1/6400", 0xa0: "1/8000",
    ]

    public static let iso: [UInt32: String] = [
        0x00: "Auto", 0x40: "50", 0x48: "100", 0x4b: "125", 0x4d: "160", 0x50: "200", 0x53: "250",
        0x55: "320", 0x58: "400", 0x5b: "500", 0x5d: "640", 0x60: "800", 0x63: "1000",
        0x65: "1250", 0x68: "1600", 0x6b: "2000", 0x6d: "2500", 0x70: "3200", 0x73: "4000",
        0x75: "5000", 0x78: "6400", 0x7b: "8000", 0x7d: "10000", 0x80: "12800", 0x83: "16000",
        0x85: "20000", 0x88: "25600", 0x8b: "32000", 0x8d: "40000", 0x90: "51200",
        0x98: "102400",
    ]

    public static let whiteBalance: [UInt32: String] = [
        0: "Auto", 1: "Ánh nắng", 2: "Trời mây", 3: "Đèn sợi đốt", 4: "Đèn huỳnh quang",
        5: "Flash", 6: "Tuỳ chỉnh", 8: "Bóng râm", 9: "Nhiệt độ màu", 23: "Auto (ưu tiên trắng)",
    ]

    /// Shooting mode (0xD105 / 0xD138). Numbering after libgphoto2; only the common
    /// modes are listed. Unknown values are shown raw so they can be calibrated from logs.
    public static let shootingMode: [UInt32: String] = [
        0: "P", 1: "Tv", 2: "Av", 3: "M", 4: "B", 5: "A-DEP", 6: "DEP", 7: "C", 9: "A+",
    ]

    /// AF operation (0xD108).
    public static let focusMode: [UInt32: String] = [
        0: "ONE SHOT", 1: "SERVO", 2: "AI FOCUS", 3: "MF",
    ]

    /// Metering (0xD107).
    public static let metering: [UInt32: String] = [
        1: "Điểm", 3: "Đánh giá", 4: "Một phần", 5: "Trung tâm",
    ]

    /// Drive mode (0xD106), after libgphoto2's table. Short labels for the shooting panel.
    public static let driveMode: [UInt32: String] = [
        0x00: "Đơn", 0x01: "Liên tiếp", 0x04: "Liên tiếp H", 0x05: "Liên tiếp L",
        0x06: "Đơn im lặng", 0x07: "Hẹn giờ liên tiếp", 0x10: "Hẹn giờ 10s", 0x11: "Hẹn giờ 2s",
        0x12: "Liên tiếp H+", 0x13: "Đơn im lặng", 0x14: "Liên tiếp im lặng",
    ]

    /// Picture Style (0xD110), after libgphoto2's table.
    public static let pictureStyle: [UInt32: String] = [
        0x81: "Chuẩn", 0x82: "Chân dung", 0x83: "Phong cảnh", 0x84: "Trung tính", 0x85: "Trung thực",
        0x86: "Đơn sắc", 0x87: "Tự động", 0x88: "Chi tiết mịn", 0x21: "Người dùng 1", 0x22: "Người dùng 2",
        0x23: "Người dùng 3",
    ]

    /// Battery level from Canon's BatteryPower (0xD111). EOS bodies report a level code, not a
    /// percentage (libgphoto2: 0 = low, 5 = 25%, 1 = 50%, 4 = 75%, 2 = full). Values 6...100 are
    /// taken as a real percentage in case a body reports one. Returns nil for unknown codes.
    public static func batteryPercent(fromCanon raw: UInt32) -> Int? {
        switch raw {
        case 0: return 10
        case 5: return 25
        case 1: return 50
        case 4: return 75
        case 2: return 100
        case 6...100: return Int(raw)
        default: return nil
        }
    }

    /// True when BatteryPower is one of Canon's coarse level codes (no exact percentage).
    public static func isCoarseBattery(_ raw: UInt32) -> Bool { raw <= 5 }

    /// Live view AF method (0xD1BA), names as on Canon's menus.
    public static let afMethod: [UInt32: String] = [
        0: "Nhanh", 1: "1 điểm", 2: "Khuôn mặt + Bám", 3: "Nhiều điểm", 4: "Vùng",
        5: "Mở rộng (chữ thập)", 6: "Mở rộng (xung quanh)", 7: "Vùng lớn ngang", 8: "Vùng lớn dọc",
        9: "Catch AF", 10: "Điểm nhỏ (Spot)", 11: "Vùng linh hoạt 1", 12: "Vùng linh hoạt 2",
        13: "Vùng linh hoạt 3", 14: "Toàn vùng",
    ]

    /// Values to offer when the camera has not sent its allowed list for a property.
    /// These are the usual EOS RP choices (assumption); the camera rejects what it does not take.
    public static func fallbackOptions(_ prop: CanonProp) -> [UInt32] {
        switch prop {
        case .focusMode: return [0, 1]
        case .afMethod: return [2, 4, 1, 5, 6, 10]
        case .driveMode: return [0, 4, 5, 0x10, 0x11, 7]
        default: return []
        }
    }

    /// Drive modes that shoot a burst while the shutter is held.
    public static func isContinuousDrive(_ raw: UInt32) -> Bool {
        [0x01, 0x04, 0x05, 0x12, 0x14].contains(raw)
    }

    /// Exposure compensation is a signed byte in 1/8 EV steps (0x03 = +1/3, 0x05 = +2/3, 0x08 = +1).
    public static func exposureCompensationLabel(_ raw: UInt32) -> String {
        let v = Int8(bitPattern: UInt8(truncatingIfNeeded: raw))
        if v == 0 { return "0" }
        let sign = v > 0 ? "+" : "−"
        let a = Int(abs(Int(v)))
        let whole = a / 8
        let rem = a % 8
        let frac: String
        switch rem {
        case 0: frac = ""
        case 3: frac = "1/3"
        case 4: frac = "1/2"
        case 5: frac = "2/3"
        default: frac = "\(rem)/8"
        }
        if whole == 0 { return sign + frac }
        return frac.isEmpty ? "\(sign)\(whole)" : "\(sign)\(whole) \(frac)"
    }

    public static func label(prop: CanonProp, value: UInt32) -> String {
        switch prop {
        case .aperture: return aperture[value] ?? String(format: "Av 0x%02X", value)
        case .shutterSpeed: return shutter[value] ?? String(format: "Tv 0x%02X", value)
        case .iso: return iso[value].map { $0 == "Auto" ? "ISO Auto" : "ISO \($0)" } ?? String(format: "ISO 0x%02X", value)
        case .exposureCompensation: return exposureCompensationLabel(value) + " EV"
        case .whiteBalance: return whiteBalance[value] ?? "WB \(value)"
        case .colorTemperature: return "\(value)K"
        case .autoExposureMode, .autoExposureModeDial: return shootingMode[value] ?? "Mode \(value)"
        case .focusMode: return focusMode[value] ?? "AF \(value)"
        case .meteringMode: return metering[value] ?? "Đo \(value)"
        case .availableShots: return "[\(value)]"
        case .driveMode: return driveMode[value] ?? "Drive \(value)"
        case .pictureStyle: return pictureStyle[value] ?? String(format: "Style 0x%02X", value)
        case .afMethod: return afMethod[value] ?? "AF \(value)"
        case .continuousAF: return value == 0 ? "Tắt" : "Bật"
        default: return String(value)
        }
    }
}

public enum CanonPayload {
    /// Data phase for SetDevicePropValueEx (0x9110): UInt32 size(=12), UInt32 prop, UInt32 value.
    public static func setProperty(_ prop: UInt32, value: UInt32) -> Data {
        var w = ByteWriter()
        w.u32(12)
        w.u32(prop)
        w.u32(value)
        return w.data
    }
}

public enum LiveViewFrame {
    /// Extracts the JPEG from a GetViewFinderData payload. Canon wraps the JPEG in records
    /// (UInt32 size, UInt32 type, data; type 1 = image). We look for the record first and
    /// fall back to scanning for the JPEG SOI/EOI markers.
    public static func extractJPEG(_ payload: Data) -> Data? {
        let r = ByteReader(payload)
        var pos = 0
        while pos + 8 <= r.data.count {
            guard let size = r.u32(at: pos), let type = r.u32(at: pos + 4), size >= 8 else { break }
            let end = pos + Int(size)
            if end > r.data.count { break }
            if type == 1, end - pos > 12, r.u8(at: pos + 8) == 0xFF, r.u8(at: pos + 9) == 0xD8 {
                return r.data.subdata(in: (pos + 8)..<end)
            }
            pos = end
        }
        return scanForJPEG(r.data)
    }

    /// Splits a GetViewFinderData payload into its records (type, payload without the 8-byte
    /// header). Type 1 is the JPEG; other types carry extra data whose meaning is not
    /// documented, which the app logs so it can be decoded later (for example level data).
    /// The camera's electronic level from a live view reply: record 0x10 holds two words, then roll
    /// and pitch in hundredths of a degree (0...36000). Found on an EOS R6 Mark III by the
    /// Groundglass project; nil when the camera does not send the record.
    public static func level(_ payload: Data) -> CameraLevel? {
        guard let body = chunks(payload).first(where: { $0.type == 0x10 })?.data else { return nil }
        let r = ByteReader(body)
        guard let roll = r.u32(at: 8), let pitch = r.u32(at: 12), roll <= 36000, pitch <= 36000 else { return nil }
        func degrees(_ v: UInt32) -> Double {
            let d = Double(v) / 100
            return d > 180 ? d - 360 : d
        }
        return CameraLevel(roll: degrees(roll), pitch: degrees(pitch))
    }

    public static func chunks(_ payload: Data) -> [(type: UInt32, data: Data)] {
        let r = ByteReader(payload)
        var out: [(type: UInt32, data: Data)] = []
        var pos = 0
        while pos + 8 <= r.data.count {
            guard let size = r.u32(at: pos), let type = r.u32(at: pos + 4), size >= 8 else { break }
            let end = pos + Int(size)
            if end > r.data.count { break }
            out.append((type, r.data.subdata(in: (pos + 8)..<end)))
            pos = end
        }
        return out
    }

    static func scanForJPEG(_ d: Data) -> Data? {
        guard d.count > 4 else { return nil }
        var start: Int?
        for i in 0..<(d.count - 1) where d[i] == 0xFF && d[i + 1] == 0xD8 {
            start = i
            break
        }
        guard let s = start else { return nil }
        var i = d.count - 2
        while i > s {
            if d[i] == 0xFF && d[i + 1] == 0xD9 { return d.subdata(in: s..<(i + 2)) }
            i -= 1
        }
        return nil
    }
}

/// Tilt reported by the camera itself, in degrees: roll left/right, pitch up/down.
/// One of the camera's own AF frames from live view block 0x08, in sensor pixels.
/// Status as seen on the EOS RP and R6 Mark III: 48 waiting, 17 or 18 focus held,
/// 32 or 34 the whole AF area (not drawn).
public struct CameraAFFrame: Equatable {
    public var status: UInt32
    public var x: UInt32, y: UInt32, width: UInt32, height: UInt32
    public init(status: UInt32, x: UInt32, y: UInt32, width: UInt32, height: UInt32) {
        self.status = status; self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var isFocused: Bool { status == 17 || status == 18 }
    public var isWholeArea: Bool { status == 32 || status == 34 }
    /// 0 is a frame the camera does not show (seen on the EOS RP for unused zone cells).
    public var isHidden: Bool { status == 0 }

    /// The frames to draw, as the camera's own screen does. With many frames (the EOS RP sends
    /// a 143-cell grid in Face + Tracking and zone modes) only cells holding focus are drawn;
    /// with a few (1-point: 1, expanded: 9) the waiting frames are drawn too.
    public static func visible(_ frames: [CameraAFFrame]) -> [CameraAFFrame] {
        let shown = frames.filter { !$0.isHidden && !$0.isWholeArea }
        return frames.count > 20 ? shown.filter(\.isFocused) : shown
    }
}

extension LiveViewFrame {
    /// Sensor size in pixels from block 0x0e (EOS RP: 6240 x 4148).
    public static func sensorSize(_ payload: Data) -> (width: UInt32, height: UInt32)? {
        guard let body = chunks(payload).first(where: { $0.type == 0x0E })?.data else { return nil }
        let r = ByteReader(body)
        guard let w = r.u32(at: 0), let h = r.u32(at: 4), w > 0, h > 0 else { return nil }
        return (w, h)
    }

    /// AF frames from block 0x08: a count, then status, one unknown word, x, y, width, height each.
    /// nil when the block is absent (the camera did not send AF frames with this picture).
    public static func afFrames(_ payload: Data) -> [CameraAFFrame]? {
        guard let body = chunks(payload).first(where: { $0.type == 0x08 })?.data else { return nil }
        let r = ByteReader(body)
        guard let count = r.u32(at: 0), count < 1000 else { return [] }
        return (0..<Int(count)).compactMap { i in
            let o = 4 + i * 24
            guard let s = r.u32(at: o), let x = r.u32(at: o + 8), let y = r.u32(at: o + 12),
                  let w = r.u32(at: o + 16), let h = r.u32(at: o + 20) else { return nil }
            return CameraAFFrame(status: s, x: x, y: y, width: w, height: h)
        }
    }

    /// Live view AF activity from block 0x07 on the EOS RP: 2 while AF runs, 1 when it stopped.
    public static func afActive(_ payload: Data) -> Bool? {
        guard let body = chunks(payload).first(where: { $0.type == 0x07 })?.data,
              let v = ByteReader(body).u32(at: 0) else { return nil }
        return v == 2
    }
}

public struct CameraLevel: Equatable {
    public var roll: Double
    public var pitch: Double
    public init(roll: Double, pitch: Double) {
        self.roll = roll
        self.pitch = pitch
    }
    /// Within half a degree, as the camera's own level turns green.
    public var isLevel: Bool { abs(roll) < 0.5 }
}
