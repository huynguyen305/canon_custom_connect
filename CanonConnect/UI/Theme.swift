import SwiftUI
import UIKit

/// The app's colors. The accent is the user's choice (Settings) and marks what is being adjusted
/// or can be tapped. Green stays reserved for focus and red for delete and record.
final class Theme: ObservableObject {
    static let shared = Theme()
    private static let key = "theme.accent"

    struct Preset: Identifiable {
        let name: String
        let hex: String
        var id: String { hex }
    }

    static let presets: [Preset] = [
        Preset(name: "Hổ phách", hex: "FFC53D"), Preset(name: "Xanh trời", hex: "74C7FF"),
        Preset(name: "Tím", hex: "BBA8FF"), Preset(name: "Hồng", hex: "FF9ECB"),
        Preset(name: "Ngọc", hex: "5FD9D3"), Preset(name: "Trắng", hex: "F3F4F1"),
    ]

    @Published var hex: String {
        didSet { UserDefaults.standard.set(hex, forKey: Self.key) }
    }

    private init() {
        hex = UserDefaults.standard.string(forKey: Self.key) ?? Self.presets[0].hex
    }

    var accent: Color { Color(uiColor: UIColor(hex: hex)) }
    var name: String { Self.presets.first { $0.hex == hex }.map { tr($0.name) } ?? tr("Tự chọn") }
    var isCustom: Bool { !Self.presets.contains { $0.hex == hex } }

    /// Any color can be picked; dark ones are lightened until text in that color reads well on
    /// the app's dark background.
    func setCustom(_ color: Color) { hex = UIColor(color).lightenedForDark().hexString }
}

enum Palette {
    static let ground = Color(red: 0.051, green: 0.055, blue: 0.063)
    static let card = Color(red: 0.09, green: 0.098, blue: 0.11)
    static let panel = Color(red: 0.129, green: 0.141, blue: 0.161)
    static let raised = Color(red: 0.184, green: 0.196, blue: 0.22)
    static let ink = Color(red: 0.09, green: 0.075, blue: 0.04)
    static let text = Color(red: 0.953, green: 0.957, blue: 0.945)
    static let dim = Color(red: 0.69, green: 0.71, blue: 0.735)
    static let focus = Color(red: 0.29, green: 0.87, blue: 0.5)
    static let danger = Color(red: 1, green: 0.54, blue: 0.5)
}

extension UIColor {
    convenience init(hex: String) {
        let v = UInt32(hex, radix: 16) ?? 0xFFC53D
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    private var rgb: (r: CGFloat, g: CGFloat, b: CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func unit(_ x: CGFloat) -> CGFloat { min(1, max(0, x)) }
        return (unit(r), unit(g), unit(b))
    }

    var hexString: String {
        let c = rgb
        return String(format: "%02X%02X%02X", Int((c.r * 255).rounded()), Int((c.g * 255).rounded()), Int((c.b * 255).rounded()))
    }

    /// WCAG relative luminance.
    private var luminance: CGFloat {
        func lin(_ x: CGFloat) -> CGFloat { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let c = rgb
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    func lightenedForDark() -> UIColor {
        var c = self
        var steps = 0
        while c.luminance < 0.34, steps < 40 {
            let x = c.rgb
            c = UIColor(red: x.r + (1 - x.r) * 0.08, green: x.g + (1 - x.g) * 0.08, blue: x.b + (1 - x.b) * 0.08, alpha: 1)
            steps += 1
        }
        return c
    }
}

// MARK: - Shared controls

/// A choice in a row of choices. The chosen one is filled with the theme color.
struct ChoiceChip: View {
    let title: String
    let isOn: Bool
    var height: CGFloat = 44
    let action: () -> Void
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 14)
                .frame(minHeight: height)
                .foregroundStyle(isOn ? Palette.ink : Palette.text)
                .background(isOn ? theme.accent : Palette.panel, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A caption with a sideways row of choices under it.
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    let values: [Value]
    let selected: Value?
    let label: (Value) -> String
    let pick: (Value) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnote).foregroundStyle(Palette.dim).padding(.horizontal, 16)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(values, id: \.self) { v in
                            ChoiceChip(title: label(v), isOn: v == selected) { pick(v) }.id(v)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .onAppear { if let selected { proxy.scrollTo(selected, anchor: .center) } }
            }
        }
    }
}

/// Full-width main button in the theme color (or red for deleting).
struct MainButtonStyle: ButtonStyle {
    var fill: Color?
    var text: Color = Palette.ink
    @ObservedObject private var theme = Theme.shared
    @Environment(\.isEnabled) private var enabled

    init(fill: Color? = nil, text: Color = Palette.ink) {
        self.fill = fill
        self.text = text
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(text)
            .background(fill ?? theme.accent, in: RoundedRectangle(cornerRadius: 12))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

/// Icon with its name under it, for the action bars.
struct NamedAction: View {
    let title: String
    let icon: String
    var color: Color = Palette.text
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20)).frame(height: 24)
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(color)
        .opacity(disabled ? 0.35 : 1)
        .disabled(disabled)
    }
}

/// Title bar used by the full-screen tools: a text button on each side of the title.
struct ToolBarRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    let leading: String
    let onLeading: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                Text(title).font(.headline).lineLimit(1)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(Palette.dim).lineLimit(1) }
            }
            .padding(.horizontal, 96)
            HStack {
                Button(leading, action: onLeading).font(.body.weight(.semibold)).foregroundStyle(theme.accent)
                    .frame(minHeight: 44)
                Spacer()
                trailing()
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .foregroundStyle(Palette.text)
    }
}

extension View {
    /// Short message shown over a screen; clears itself where it is set.
    func notice(_ text: String?) -> some View {
        overlay(alignment: .bottom) {
            if let text {
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Palette.text, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 24).padding(.bottom, 14)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: text)
    }
}

// MARK: - Deleting with one question

/// Deletes photos of the phone library and makes sure the user is asked exactly once.
/// Photos in iPhone Photos: iOS always asks before an app may delete, and that can't be turned
/// off, so the app asks nothing itself and sends everything in one request. Files that exist only
/// in the app: iOS doesn't ask, so the app does.
private struct DeleteOnce: ViewModifier {
    @Binding var request: Set<String>?
    let captures: CaptureCoordinator
    let done: (Bool) -> Void
    @State private var appOnly: Set<String>?

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { ids in
                guard let ids else { return }
                request = nil
                let all = ids.union(captures.bin)
                let chosen = captures.items.filter { all.contains($0.id) }
                guard !chosen.isEmpty else { return }
                if chosen.contains(where: \.inPhotos) {
                    Task { done(await captures.deleteItems(all)) }
                } else {
                    appOnly = all
                }
            }
            .alert(tr("Xoá %@ tệp chỉ có trong app?", "\(appOnly?.count ?? 0)"),
                   isPresented: Binding(get: { appOnly != nil }, set: { if !$0 { appOnly = nil } }),
                   presenting: appOnly) { ids in
                Button(tr("Xoá"), role: .destructive) { Task { done(await captures.deleteItems(ids)) } }
                Button(tr("Huỷ"), role: .cancel) {
                    captures.bin = []
                    done(false)
                }
            } message: { _ in
                Text(tr("Các tệp này chưa có trong Ảnh nên không lấy lại được. Ảnh trên thẻ nhớ vẫn còn."))
            }
    }
}

extension View {
    func deleteOnce(_ request: Binding<Set<String>?>, captures: CaptureCoordinator,
                    done: @escaping (Bool) -> Void = { _ in }) -> some View {
        modifier(DeleteOnce(request: request, captures: captures, done: done))
    }
}
