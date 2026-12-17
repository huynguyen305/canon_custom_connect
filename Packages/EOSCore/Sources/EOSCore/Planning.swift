import Foundation

/// What to keep after a shot when a color style is selected.
public enum StyleSaveMode: String, CaseIterable, Codable, Identifiable {
    /// Only the camera's own files.
    case originalOnly
    /// Camera files plus an extra styled JPEG.
    case originalAndStyled
    /// Only the styled JPEG goes to Photos. Camera files stay inside the app.
    case styledOnly

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .originalOnly: return "Chỉ ảnh gốc"
        case .originalAndStyled: return "Gốc + bản style"
        case .styledOnly: return "Chỉ bản style"
        }
    }
}

/// Decides, for one downloaded file, what goes to Photos and whether a styled copy is made.
public struct SavePlan: Equatable {
    public var saveOriginalToPhotos: Bool
    public var makeStyledCopy: Bool
    public var saveStyledToPhotos: Bool

    public init(saveOriginalToPhotos: Bool, makeStyledCopy: Bool, saveStyledToPhotos: Bool) {
        self.saveOriginalToPhotos = saveOriginalToPhotos
        self.makeStyledCopy = makeStyledCopy
        self.saveStyledToPhotos = saveStyledToPhotos
    }

    /// - Parameters:
    ///   - kind: the downloaded file's kind. Styled copies are only made from JPEGs.
    ///   - styleActive: false when the neutral look is selected.
    ///   - saveToPhotos: the user's master switch for writing to the Photos library.
    public static func make(kind: CapturedFileKind, mode: StyleSaveMode,
                            styleActive: Bool, saveToPhotos: Bool) -> SavePlan {
        let styled = styleActive && kind == .jpeg && mode != .originalOnly
        // "Styled only" keeps camera files out of Photos, but only while a style is active;
        // with no style there is nothing else to save, so the original goes through.
        let hideOriginal = styleActive && mode == .styledOnly
        return SavePlan(saveOriginalToPhotos: saveToPhotos && !hideOriginal,
                        makeStyledCopy: styled,
                        saveStyledToPhotos: saveToPhotos && styled)
    }
}

/// Groups items by calendar day, newest day first, keeping each day's items newest first.
public enum DayGrouping {
    public struct Group<T> {
        /// Start of the day, or nil for items without a date.
        public let day: Date?
        public let items: [T]
    }

    public static func group<T>(_ items: [T], calendar: Calendar = .current,
                                date: (T) -> Date?) -> [Group<T>] {
        var buckets: [Date: [(Date, T)]] = [:]
        var undated: [T] = []
        for item in items {
            if let d = date(item) {
                buckets[calendar.startOfDay(for: d), default: []].append((d, item))
            } else {
                undated.append(item)
            }
        }
        var out = buckets.keys.sorted(by: >).map { day in
            Group(day: day, items: buckets[day]!.sorted { $0.0 > $1.0 }.map { $0.1 })
        }
        if !undated.isEmpty { out.append(Group(day: nil, items: undated)) }
        return out
    }
}

/// Maps a tap on the on-screen image (0...1, origin top-left) to Canon's TouchAfPosition
/// coordinates. The 0...8191 range on both axes is what the first version used and what
/// worked on Huy's EOS RP; it is still logged on device in case it needs correcting.
public enum TouchAF {
    public static func cameraPoint(normalizedX x: Double, y: Double,
                                   width: Double = 8192, height: Double = 8192) -> (UInt32, UInt32) {
        let cx = max(0, min(1, x)) * (width - 1)
        let cy = max(0, min(1, y)) * (height - 1)
        return (UInt32(cx.rounded()), UInt32(cy.rounded()))
    }
}


/// Turns a gravity vector (device axes, in g, as CoreMotion reports it) into roll and pitch in
/// degrees for the way the screen is held. Roll is the tilt of the horizon (positive when the
/// right side is lower), pitch is how far the back of the phone points up (+) or down (−).
public enum LevelMath {
    public enum Orientation { case portrait, landscapeLeft, landscapeRight, portraitUpsideDown }

    public static func angles(gx: Double, gy: Double, gz: Double, orientation: Orientation) -> (roll: Double, pitch: Double) {
        // Screen "up" and "right" expressed in device axes (x right, y up in portrait, z out of screen).
        let up: (Double, Double), right: (Double, Double)
        switch orientation {
        case .portrait: up = (0, 1); right = (1, 0)
        case .portraitUpsideDown: up = (0, -1); right = (-1, 0)
        case .landscapeLeft: up = (-1, 0); right = (0, 1)
        case .landscapeRight: up = (1, 0); right = (0, -1)
        }
        let gUp = gx * up.0 + gy * up.1
        let gRight = gx * right.0 + gy * right.1
        let roll = atan2(gRight, -gUp) * 180 / .pi
        let pitch = asin(max(-1, min(1, gz))) * 180 / .pi
        return (roll, pitch)
    }

    /// Canon shows the level green within about 1 degree.
    public static func isLevel(_ degrees: Double, tolerance: Double = 1) -> Bool {
        abs(degrees) <= tolerance
    }
}
