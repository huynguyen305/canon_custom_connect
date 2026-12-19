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
    /// A tap at (x, y), 0...1 on the live view picture, in sensor pixels for TouchAfPosition
    /// (0x915B), sent as [3, x, y] like open-eos-control and Groundglass do.
    /// `sensor` comes from live view block 0x0e; the RP default is used until it arrives.
    public static func sensorPoint(normalizedX x: Double, y: Double,
                                   sensor: (width: UInt32, height: UInt32) = (6240, 4160)) -> (UInt32, UInt32) {
        let cx = max(0, min(1, x)) * Double(sensor.width)
        let cy = max(0, min(1, y)) * Double(sensor.height)
        return (UInt32(min(cx.rounded(), Double(sensor.width - 1))), UInt32(min(cy.rounded(), Double(sensor.height - 1))))
    }

    public static func cameraPoint(normalizedX x: Double, y: Double,
                                   width: Double = 8192, height: Double = 8192) -> (UInt32, UInt32) {
        let cx = max(0, min(1, x)) * (width - 1)
        let cy = max(0, min(1, y)) * (height - 1)
        return (UInt32(cx.rounded()), UInt32(cy.rounded()))
    }
}
