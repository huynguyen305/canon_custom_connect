import Foundation
import Combine
import EOSCore

/// A named group of camera settings applied with one tap.
struct ShootSetup: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    /// Canon property code to value. Settings that are not listed stay as they are.
    var values: [UInt32: UInt32]
}

/// Built-in and saved setups, plus the settings of the previous session ("Last used").
///
/// Connecting never sends anything: the camera's own values are shown. Tapping a setup, "Last
/// used" included, is a new change from the app like any other.
@MainActor
final class SetupStore: ObservableObject {
    static let tracked: [CanonProp] = [.shutterSpeed, .aperture, .iso, .exposureCompensation, .focusMode, .afMethod, .driveMode]

    /// Codes from `CanonValues`: 0x78 = 1/250, 0x60 = 1/30, 0x28 = f/4.0, 0x38 = f/8.0, ISO 0 = Auto,
    /// AF method 2 = face + tracking, 1 = 1-point, drive 4 = continuous H, 0x11 = 2 s timer.
    static let builtIn: [ShootSetup] = [
        make("kids", "Trẻ em trong nhà", [.shutterSpeed: 0x78, .aperture: 0x28, .iso: 0, .exposureCompensation: 0,
                                          .focusMode: 1, .afMethod: 2, .driveMode: 4]),
        make("travel", "Du lịch", [.aperture: 0x38, .iso: 0, .exposureCompensation: 0, .focusMode: 0, .afMethod: 1, .driveMode: 0]),
        make("night", "Phố đêm", [.shutterSpeed: 0x60, .aperture: 0x28, .iso: 0, .exposureCompensation: 0,
                                  .focusMode: 0, .afMethod: 1, .driveMode: 0x11]),
    ]

    @Published private(set) var saved: [ShootSetup] = []
    @Published private(set) var lastUsed: ShootSetup?
    private var follow: AnyCancellable?

    private static let savedKey = "shoot.setups"
    private static let lastKey = "shoot.lastValues"

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.savedKey),
           let list = try? JSONDecoder().decode([ShootSetup].self, from: d) { saved = list }
        lastUsed = Self.loadLast()
    }

    var all: [ShootSetup] { (lastUsed.map { [$0] } ?? []) + Self.builtIn + saved }

    private static func make(_ id: String, _ name: String, _ v: [CanonProp: UInt32]) -> ShootSetup {
        ShootSetup(id: id, name: name, values: Dictionary(uniqueKeysWithValues: v.map { ($0.key.rawValue, $0.value) }))
    }

    private static func loadLast() -> ShootSetup? {
        guard let d = UserDefaults.standard.data(forKey: lastKey),
              let v = try? JSONDecoder().decode([UInt32: UInt32].self, from: d), !v.isEmpty else { return nil }
        return ShootSetup(id: "last", name: "Dùng lần trước", values: v)
    }

    /// Call once the camera has sent its settings. Keeps the previous session's values as "Last
    /// used" and records this session's as they change. Returns true when the camera's settings
    /// differ from last time.
    func sessionStarted(_ s: CanonEOSSession) -> Bool {
        lastUsed = Self.loadLast()
        let differs = lastUsed.map { !matches($0, s) } ?? false
        follow = s.$values
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { values in
                var keep: [UInt32: UInt32] = [:]
                for p in Self.tracked { if let v = values[p] { keep[p.rawValue] = v } }
                guard !keep.isEmpty, let d = try? JSONEncoder().encode(keep) else { return }
                UserDefaults.standard.set(d, forKey: Self.lastKey)
            }
        return differs
    }

    /// The value to send: the wanted one, or for aperture the nearest the lens offers.
    /// nil when the camera doesn't let the app change this setting in the current mode.
    private func target(_ p: CanonProp, _ want: UInt32, _ s: CanonEOSSession) -> UInt32? {
        let opts = s.options(for: p)
        if opts.contains(want) { return want }
        guard p == .aperture else { return nil }
        return opts.min { abs(Int($0) - Int(want)) < abs(Int($1) - Int(want)) }
    }

    func matches(_ setup: ShootSetup, _ s: CanonEOSSession) -> Bool {
        var compared = 0
        for p in Self.tracked {
            guard let want = setup.values[p.rawValue], let t = target(p, want, s) else { continue }
            guard s.values[p] == t else { return false }
            compared += 1
        }
        return compared > 0
    }

    /// Sends the setup. Returns the settings the camera doesn't allow in its current mode.
    func apply(_ setup: ShootSetup, to s: CanonEOSSession) async -> [CanonProp] {
        var skipped: [CanonProp] = []
        for p in Self.tracked {
            guard let want = setup.values[p.rawValue], s.values[p] != want else { continue }
            guard let t = target(p, want, s) else { skipped.append(p); continue }
            if s.values[p] != t { await s.set(p, t) }
        }
        return skipped
    }

    func saveCurrent(name: String, from s: CanonEOSSession) {
        var v: [UInt32: UInt32] = [:]
        for p in Self.tracked where !s.options(for: p).isEmpty { if let x = s.values[p] { v[p.rawValue] = x } }
        guard !v.isEmpty else { return }
        saved.append(ShootSetup(id: UUID().uuidString, name: name, values: v))
        store()
    }

    func remove(_ setup: ShootSetup) {
        saved.removeAll { $0.id == setup.id }
        store()
    }

    private func store() {
        if let d = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(d, forKey: Self.savedKey) }
    }
}

/// Setting names for messages and the shooting screen.
func propName(_ p: CanonProp) -> String {
    switch p {
    case .shutterSpeed: return tr("Tốc độ")
    case .aperture: return tr("Khẩu độ")
    case .iso: return "ISO"
    case .exposureCompensation: return tr("Bù sáng")
    case .focusMode: return tr("Chế độ lấy nét")
    case .afMethod: return tr("Vùng lấy nét")
    case .driveMode: return tr("Chế độ màn trập")
    case .whiteBalance: return tr("Cân bằng trắng")
    case .meteringMode: return tr("Đo sáng")
    case .pictureStyle: return tr("Picture Style (trong máy)")
    case .autoExposureMode, .autoExposureModeDial: return tr("Chế độ chụp")
    default: return "\(p)"
    }
}

/// A setting's value without repeating its name ("1/250", "f/4.0", "Auto", "+1/3").
func shortValue(_ p: CanonProp, _ v: UInt32?) -> String {
    guard let v else { return "–" }
    let l = trLabel(prop: p, value: v)
    switch p {
    case .iso: return l.replacingOccurrences(of: "ISO ", with: "")
    case .exposureCompensation: return l.replacingOccurrences(of: " EV", with: "")
    default: return l
    }
}
