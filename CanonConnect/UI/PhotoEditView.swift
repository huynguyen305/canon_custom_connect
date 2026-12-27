import SwiftUI
import EOSCore

/// The one editor, for a single photo or many at once. RAW files get the full tools; JPEG and
/// HEIF get styles and denoise. The photo stays pinned on top while the tools change below.
struct PhotoEditView: View {
    let items: [CapturedItem]
    @EnvironmentObject var captures: CaptureCoordinator
    @EnvironmentObject var looks: LookStore

    var body: some View { Editor(items: items, captures: captures, looks: looks) }
}

private enum EditTool: String, CaseIterable, Identifiable {
    case profile, style, light, color, curve, detail, denoise
    var id: String { rawValue }
    var title: String {
        switch self {
        case .profile: return tr("Hồ sơ")
        case .style: return "Style"
        case .light: return tr("Sáng tối")
        case .color: return tr("Màu")
        case .curve: return tr("Đường cong")
        case .detail: return tr("Chi tiết")
        case .denoise: return tr("Khử nhiễu")
        }
    }
    var icon: String {
        switch self {
        case .profile, .style: return "camera.filters"
        case .light: return "sun.max"
        case .color: return "drop"
        case .curve: return "point.topleft.down.curvedto.point.bottomright.up"
        case .detail: return "triangle.lefthalf.filled"
        case .denoise: return "sparkles"
        }
    }
}

private struct Editor: View {
    @StateObject private var edit: EditSession
    @EnvironmentObject var captures: CaptureCoordinator
    @EnvironmentObject var looks: LookStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    @ObservedObject private var theme = Theme.shared
    @State private var tool: EditTool
    @State private var holding = false
    @State private var saving = false
    @StateObject private var thumbs = StyleThumbnails()

    init(items: [CapturedItem], captures: CaptureCoordinator, looks: LookStore) {
        let e = EditSession(items: items, captures: captures, looks: looks)
        _edit = StateObject(wrappedValue: e)
        _tool = State(initialValue: e.isRaw ? .profile : .style)
    }

    private var tools: [EditTool] { edit.isRaw ? [.profile, .light, .color, .curve, .detail, .denoise] : [.style, .denoise] }

    var body: some View {
        VStack(spacing: 0) {
            header
            if vSize == .compact {
                HStack(spacing: 0) {
                    VStack(spacing: 0) { photo; quickRow }
                    VStack(spacing: 0) { film; controls; toolBar }.frame(width: 340)
                }
            } else {
                photo.frame(height: 280)
                quickRow
                film
                controls
                toolBar
            }
        }
        .foregroundStyle(Palette.text)
        .background(Palette.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task { await edit.show(0) }
        .task(id: "\(tool.rawValue)|\(edit.url?.path ?? "")") { if tool == .denoise { await edit.openDetail() } }
        .onChange(of: edit.url) { url in
            if !edit.isRaw, let url { thumbs.setBase(url: url, key: url.path) }
        }
        .sheet(isPresented: $saving) {
            SaveSheet(edit: edit) { line in
                captures.lastMessage = line
                saving = false
                dismiss()
            }
        }
    }

    private var header: some View {
        ToolBarRow(title: edit.items.count > 1 ? tr("Sửa %@ ảnh", "\(edit.items.count)") : edit.item?.name ?? "",
                   subtitle: edit.items.count > 1 ? edit.item?.name : edit.iso.map { "ISO \($0)" },
                   leading: tr("Huỷ"), onLeading: { dismiss() }) {
            Button(edit.items.count > 1 ? tr("Lưu %@", "\(edit.items.count)") : tr("Lưu")) { saving = true }
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 14).frame(height: 36)
                .foregroundStyle(Palette.ink)
                .background(theme.accent, in: RoundedRectangle(cornerRadius: 9))
                .opacity(edit.isDirty || edit.isRaw ? 1 : 0.4)
                .disabled(!(edit.isDirty || edit.isRaw))
        }
    }

    // MARK: Photo

    @ViewBuilder
    private var photo: some View {
        if tool == .denoise {
            DetailPane(edit: edit, showBefore: holding)
        } else {
            ZStack {
                Color.black
                if let img = (holding ? edit.original : nil) ?? edit.preview ?? edit.original {
                    Image(uiImage: img).resizable().scaledToFit()
                } else if edit.failed {
                    Text(tr("Không đọc được ảnh này.")).font(.subheadline)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .overlay(alignment: .topLeading) {
                if let h = edit.histogram, !holding { HistogramView(histogram: h).frame(width: 104, height: 48).padding(10) }
            }
            .overlay(alignment: .topTrailing) { if holding { tag(tr("Ảnh gốc")) } }
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.15, maximumDistance: 30, pressing: { holding = $0 }, perform: {})
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 3)
            .background(Palette.ground.opacity(0.8), in: RoundedRectangle(cornerRadius: 6)).padding(10)
    }

    private var quickRow: some View {
        HStack(spacing: 6) {
            Text(tr("Giữ: ảnh gốc")).font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(holding ? Palette.raised : Palette.panel, in: RoundedRectangle(cornerRadius: 9))
                .onLongPressGesture(minimumDuration: 0, maximumDistance: 60, pressing: { holding = $0 }, perform: {})
                .accessibilityAddTraits(.isButton)
            if edit.isRaw {
                quick(tr("Tự động")) { edit.autoTone() }
                quick(tr("Chép")) { edit.copy() }
                quick(tr("Dán"), off: !edit.canPaste) { edit.paste() }
            }
            quick(tr("Đặt lại"), off: !edit.isDirty) { edit.reset() }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func quick(_ title: String, off: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 12).frame(minHeight: 40)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .opacity(off ? 0.4 : 1)
        .disabled(off)
    }

    @ViewBuilder
    private var film: some View {
        if edit.items.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    ForEach(Array(edit.items.enumerated()), id: \.element.id) { i, item in
                        Button { Task { await edit.show(i) } } label: {
                            Thumbnail(item: item).frame(width: 46, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(i == edit.index ? theme.accent : .clear, lineWidth: 3))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
            }
        }
    }

    // MARK: Tools

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) { toolBody }
                .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private var toolBody: some View {
        switch tool {
        case .profile:
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                ForEach(RAWProfile.allCases) { p in profileTile(p) }
            }
            toggle(tr("Thêm style %@", tr(looks.selection.name)), $edit.adjustments.applyStyle)
        case .style:
            LookPicker(selected: edit.style ?? .builtIn(.neutral), thumbs: thumbs) { edit.style = $0.isNeutral ? nil : $0 }
                .padding(.horizontal, -16)
            if edit.style != nil {
                EditSlider(title: tr("Mức style"), value: Binding(get: { Float(edit.amount) }, set: { edit.amount = Double($0) }),
                           range: 0...1, neutral: 1, text: percent)
            }
        case .light:
            EditSlider(title: tr("Phơi sáng"), value: $edit.adjustments.exposure, range: -3...3, neutral: 0) { String(format: "%+.1f", $0) }
            EditSlider(title: tr("Tương phản"), value: $edit.adjustments.contrast, range: -1...1, neutral: 0, text: signed)
            EditSlider(title: tr("Vùng sáng"), value: $edit.adjustments.highlights, range: -1...0, neutral: 0, text: signed)
            EditSlider(title: tr("Vùng tối"), value: $edit.adjustments.shadows, range: 0...1, neutral: 0, text: signed)
            EditSlider(title: tr("Trắng"), value: $edit.adjustments.whites, range: -1...1, neutral: 0, text: signed)
            EditSlider(title: tr("Đen"), value: $edit.adjustments.blacks, range: -1...1, neutral: 0, text: signed)
        case .color:
            let a = edit.adjustments
            EditSlider(title: tr("Nhiệt độ màu"), value: Binding(get: { a.temperature ?? edit.asShot.kelvin }, set: { edit.adjustments.temperature = $0 }),
                       range: 2000...12000, neutral: edit.asShot.kelvin, reset: { edit.adjustments.temperature = nil }) { "\(Int($0 / 50) * 50) K" }
            EditSlider(title: "Tint", value: Binding(get: { a.tint ?? edit.asShot.tint }, set: { edit.adjustments.tint = $0 }),
                       range: -150...150, neutral: edit.asShot.tint, reset: { edit.adjustments.tint = nil }) { String(format: "%+.0f", $0) }
            if edit.items.count > 1, a.temperature == nil {
                Text(tr("Mỗi ảnh giữ cân bằng trắng riêng cho tới khi anh đổi ở đây.")).font(.footnote).foregroundStyle(Palette.dim)
            }
            EditSlider(title: "Vibrance", value: $edit.adjustments.vibrance, range: -1...1, neutral: 0, text: signed)
            EditSlider(title: tr("Bão hoà"), value: $edit.adjustments.saturation, range: 0...2, neutral: 1) { String(format: "%+.0f", ($0 - 1) * 100) }
        case .curve:
            CurveEditor(points: $edit.adjustments.curve).frame(height: 240)
            Text(tr("Kéo các điểm. Bên trái là vùng tối, bên phải là vùng sáng.")).font(.footnote).foregroundStyle(Palette.dim)
        case .detail:
            EditSlider(title: tr("Độ rõ (Clarity)"), value: $edit.adjustments.clarity, range: 0...1, neutral: 0, text: percent)
            EditSlider(title: tr("Độ nét"), value: $edit.adjustments.sharpness, range: 0...2, neutral: 0.5, text: percent)
            EditSlider(title: tr("Giảm nhiễu sáng"), value: $edit.adjustments.luminanceNR, range: 0...1, neutral: 0.2, text: percent)
            EditSlider(title: tr("Giảm nhiễu màu"), value: $edit.adjustments.colorNR, range: 0...1, neutral: 0.2, text: percent)
            toggle(tr("Sửa méo và tối góc ống kính"), $edit.adjustments.lensCorrection)
        case .denoise:
            noiseCard
            let p = edit.shownDenoise
            EditSlider(title: tr("Mức khử nhiễu"), value: Binding(get: { p.strength }, set: { v in var q = edit.shownDenoise; q.strength = v; edit.setDenoise(q) }),
                       range: 0...1, neutral: 0, text: percent)
            EditSlider(title: tr("Giữ chi tiết"), value: Binding(get: { p.detail }, set: { v in var q = edit.shownDenoise; q.detail = v; edit.setDenoise(q) }),
                       range: 0...1, neutral: 0.5, text: percent)
            EditSlider(title: tr("Nhiễu màu"), value: Binding(get: { p.color }, set: { v in var q = edit.shownDenoise; q.color = v; edit.setDenoise(q) }),
                       range: 0...1, neutral: 0.3, text: percent)
        }
    }

    private var noiseCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(noiseHead).font(.subheadline.weight(.semibold))
                Text(edit.iso.map { tr("Đo từ chính ảnh này, ISO %@.", "\($0)") } ?? tr("Đo từ chính ảnh này.")).font(.footnote).foregroundStyle(Palette.dim)
            }
            Spacer(minLength: 0)
            quick(tr("Gợi ý")) { edit.suggestDenoise() }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
    }

    private var noiseHead: String {
        guard let n = edit.noise else { return edit.measured ? tr("Không đo được nhiễu") : tr("Đang đo nhiễu…") }
        if n.isClean { return tr("Ảnh gần như không có nhiễu") }
        return max(n.sigma, n.coarse * 1.5) > 0.012 ? tr("Nhiễu nhiều") : max(n.sigma, n.coarse * 1.5) > 0.005 ? tr("Nhiễu vừa") : tr("Nhiễu ít")
    }

    private func profileTile(_ p: RAWProfile) -> some View {
        let on = edit.adjustments.profile == p
        return Button { edit.adjustments.profile = p } label: {
            VStack(alignment: .leading, spacing: 5) {
                Color.white.opacity(0.06).frame(height: 76)
                    .overlay { if let i = edit.profileThumbs[p] { Image(uiImage: i).resizable().scaledToFill() } }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? theme.accent : .clear, lineWidth: 3))
                Text(p.label).font(.footnote).foregroundStyle(on ? theme.accent : Palette.text)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value).font(.subheadline.weight(.medium)).tint(theme.accent).frame(minHeight: 48)
    }

    private func percent(_ v: Float) -> String { String(format: "%.0f", v * 100) }
    private func signed(_ v: Float) -> String { abs(v) < 0.005 ? "0" : String(format: "%+.0f", v * 100) }

    private var toolBar: some View {
        HStack(spacing: 0) {
            ForEach(tools) { t in
                Button { tool = t } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon).font(.system(size: 19)).frame(height: 24)
                        Text(t.title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(tool == t ? theme.accent : Palette.dim)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tool == t ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .overlay(alignment: .top) { Rectangle().fill(Palette.panel).frame(height: 1) }
    }
}

/// Slider with its value on the right; tapping the value puts it back.
private struct EditSlider: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let neutral: Float
    var reset: (() -> Void)?
    let text: (Float) -> String
    @ObservedObject private var theme = Theme.shared

    init(title: String, value: Binding<Float>, range: ClosedRange<Float>, neutral: Float, reset: (() -> Void)? = nil,
         text: @escaping (Float) -> String) {
        self.title = title
        _value = value
        self.range = range
        self.neutral = neutral
        self.reset = reset
        self.text = text
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.subheadline.weight(.medium))
                Spacer()
                Button { if let reset { reset() } else { value = neutral } } label: {
                    Text(text(value))
                        .font(.system(size: 18, weight: .semibold).width(.condensed).monospacedDigit())
                        .foregroundStyle(abs(value - neutral) < 0.001 ? Palette.dim : theme.accent)
                        .frame(minWidth: 60, minHeight: 32, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(tr("Chạm để đặt lại"))
            }
            Slider(value: $value, in: range).tint(theme.accent).accessibilityLabel(title)
        }
    }
}

/// Five-point tone curve; drag a point up or down.
private struct CurveEditor: View {
    @Binding var points: [Float]
    @State private var grabbed: Int?
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            Canvas { ctx, size in
                var grid = Path()
                for i in 1..<4 {
                    let x = size.width * CGFloat(i) / 4, y = size.height * CGFloat(i) / 4
                    grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
                    grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.stroke(grid, with: .color(Palette.raised), lineWidth: 1)
                var diagonal = Path()
                diagonal.move(to: CGPoint(x: 0, y: size.height)); diagonal.addLine(to: CGPoint(x: size.width, y: 0))
                ctx.stroke(diagonal, with: .color(Palette.dim.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
                let pts = points.enumerated().map { CGPoint(x: size.width * CGFloat($0.offset) / 4, y: size.height * (1 - CGFloat($0.element))) }
                var curve = Path()
                curve.move(to: pts[0])
                for i in 1..<pts.count {
                    let a = pts[i - 1], b = pts[i], c = i + 1 < pts.count ? pts[i + 1] : b, z = i > 1 ? pts[i - 2] : a
                    curve.addCurve(to: b, control1: CGPoint(x: a.x + (b.x - z.x) / 6, y: a.y + (b.y - z.y) / 6),
                                   control2: CGPoint(x: b.x - (c.x - a.x) / 6, y: b.y - (c.y - a.y) / 6))
                }
                ctx.stroke(curve, with: .color(theme.accent), lineWidth: 2.5)
                for p in pts {
                    let dot = Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18))
                    ctx.fill(dot, with: .color(Palette.ground))
                    ctx.stroke(dot, with: .color(theme.accent), lineWidth: 2.5)
                }
            }
            .contentShape(Rectangle().inset(by: -14))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let i = grabbed ?? min(4, max(0, Int((g.startLocation.x / max(w, 1) * 4).rounded())))
                    grabbed = i
                    var p = points
                    p[i] = Float(min(1, max(0, 1 - g.location.y / max(h, 1))))
                    points = p
                }
                .onEnded { _ in grabbed = nil })
        }
        // Room for the points at both ends.
        .padding(14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel(tr("Đường cong"))
    }
}

/// The photo at 100% (one photo pixel per screen pixel), dragged around or moved with the small
/// picture in the corner. Only the area on screen is filtered, so sliders stay quick.
private struct DetailPane: View {
    @ObservedObject var edit: EditSession
    let showBefore: Bool
    @Environment(\.displayScale) private var displayScale
    /// Centre of the view in photo pixels (Core Image coordinates, y up).
    @State private var center: CGPoint?
    @State private var dragStart: CGPoint?
    @State private var size: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black
                if let img = showBefore ? edit.before : (edit.after ?? edit.before) {
                    let view = viewRect
                    Image(uiImage: img).resizable()
                        .frame(width: edit.shownRect.width / displayScale, height: edit.shownRect.height / displayScale)
                        .offset(x: (edit.shownRect.minX - view.minX) / displayScale, y: (view.maxY - edit.shownRect.maxY) / displayScale)
                } else {
                    Group {
                        if edit.failed { Text(tr("Không đọc được ảnh này.")).font(.subheadline) } else { ProgressView().tint(.white) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { v in
                    let start = dragStart ?? current
                    if dragStart == nil { dragStart = start }
                    move(CGPoint(x: start.x - v.translation.width * displayScale, y: start.y + v.translation.height * displayScale))
                }
                .onEnded { _ in dragStart = nil })
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 6) {
                    Text(showBefore ? tr("Ảnh gốc") : tr("100%, kéo để xem vùng khác"))
                    if edit.detailBusy { ProgressView().controlSize(.mini).tint(.white) }
                }
                .font(.caption.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 3)
                .background(Palette.ground.opacity(0.8), in: RoundedRectangle(cornerRadius: 6)).padding(10)
            }
            .overlay(alignment: .bottomTrailing) { navigator.padding(10) }
            .onAppear { size = geo.size; refresh() }
            .onChange(of: geo.size) { size = $0; refresh() }
            .onChange(of: edit.full?.extent) { _ in center = nil; refresh() }
        }
    }

    private var extent: CGRect { edit.full?.extent ?? .zero }
    private var current: CGPoint { center ?? CGPoint(x: extent.midX, y: extent.midY) }

    private var viewRect: CGRect {
        let w = size.width * displayScale, h = size.height * displayScale, e = extent
        guard !e.isEmpty else { return CGRect(x: 0, y: 0, width: w, height: h) }
        func axis(_ c: CGFloat, _ size: CGFloat, _ lo: CGFloat, _ len: CGFloat) -> CGFloat {
            len <= size ? lo - (size - len) / 2 : min(max(c - size / 2, lo), lo + len - size)
        }
        return CGRect(x: axis(current.x, w, e.minX, e.width), y: axis(current.y, h, e.minY, e.height), width: w, height: h).integral
    }

    private func move(_ p: CGPoint) {
        let e = extent
        guard !e.isEmpty else { return }
        center = CGPoint(x: min(max(p.x, e.minX), e.maxX), y: min(max(p.y, e.minY), e.maxY))
        refresh()
    }

    private func refresh() { if edit.full != nil, size.width > 0 { edit.renderDetail(viewRect) } }

    @ViewBuilder
    private var navigator: some View {
        if let nav = edit.navigator, !extent.isEmpty {
            let e = extent, w: CGFloat = 90, h = w * e.height / e.width, v = viewRect.intersection(e)
            ZStack(alignment: .topLeading) {
                Image(uiImage: nav).resizable().frame(width: w, height: h)
                Rectangle().stroke(Color.white, lineWidth: 1.5)
                    .frame(width: max(4, v.width / e.width * w), height: max(4, v.height / e.height * h))
                    .offset(x: (v.minX - e.minX) / e.width * w, y: (e.maxY - v.maxY) / e.height * h)
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.6), lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                move(CGPoint(x: e.minX + g.location.x / w * e.width, y: e.maxY - g.location.y / h * e.height))
            })
        }
    }
}

/// How to save, then progress with Stop.
private struct SaveSheet: View {
    @ObservedObject var edit: EditSession
    let done: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = Theme.shared
    @AppStorage("edit.heif") private var heif = false
    @AppStorage("edit.size") private var size = SaveSize.full.rawValue
    @AppStorage(PhotoEditor.modeKey) private var inPlace = false

    private var editsOriginal: Bool { inPlace && edit.editableOriginals > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(edit.items.count > 1 ? tr("Lưu %@ ảnh", "\(edit.items.count)") : tr("Lưu ảnh")).font(.title3.bold())
                Spacer()
                if edit.progress == nil { Button(tr("Đóng")) { dismiss() }.foregroundStyle(theme.accent).frame(minHeight: 44) }
            }
            .padding(.horizontal, 16)
            if edit.isRaw {
                ChoiceRow(title: tr("Định dạng"), values: [false, true], selected: heif, label: { $0 ? "HEIF" : "JPEG" }) { heif = $0 }
                ChoiceRow(title: tr("Cỡ ảnh"), values: SaveSize.allCases.map(\.rawValue), selected: size,
                          label: { SaveSize(rawValue: $0)?.label ?? "" }) { size = $0 }
            } else if edit.editableOriginals > 0 {
                ChoiceRow(title: tr("Cách lưu"), values: [false, true], selected: inPlace,
                          label: { $0 ? tr("Sửa ảnh gốc") : tr("Lưu ảnh mới") }) { inPlace = $0 }
            }
            Text(edit.message ?? note).font(.footnote).foregroundStyle(Palette.dim).padding(.horizontal, 16)
            Group {
                if let p = edit.progress {
                    HStack(spacing: 12) {
                        ProgressView(value: Double(p.done), total: Double(max(p.total, 1))).tint(theme.accent)
                        Text("\(p.done)/\(p.total)").font(.subheadline.weight(.semibold).monospacedDigit())
                        Button(tr("Dừng")) { edit.stop() }.foregroundStyle(Palette.danger).font(.body.weight(.semibold)).frame(minHeight: 44)
                    }
                    .frame(minHeight: 50)
                } else {
                    Button(editsOriginal ? tr("Áp vào ảnh gốc") : tr("Lưu vào Ảnh")) {
                        edit.save(heif: heif, size: SaveSize(rawValue: size) ?? .full, inPlace: editsOriginal, done: done)
                    }
                    .buttonStyle(MainButtonStyle())
                }
            }
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        }
        .padding(.top, 18)
        .foregroundStyle(Palette.text)
        .background(Palette.card.ignoresSafeArea())
        .presentationDetents([.height(edit.isRaw ? 370 : edit.editableOriginals > 0 ? 300 : 210)])
        .interactiveDismissDisabled(edit.progress != nil)
        .preferredColorScheme(.dark)
    }

    private var note: String {
        if editsOriginal {
            let others = edit.items.count - edit.editableOriginals
            return tr("iOS hỏi một lần. Hoàn nguyên được trong app Ảnh.")
                + (others > 0 ? " " + tr("%@ ảnh chưa có trong Ảnh sẽ được bỏ qua.", "\(others)") : "")
        }
        return tr("Lưu thành ảnh mới trong Ảnh. Ảnh gốc giữ nguyên.")
    }
}
