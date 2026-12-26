import SwiftUI
import CoreImage
import EOSCore

// MARK: - Zoom, pan and swipe down to close

/// A photo that zooms like the Photos app: pinch or double-tap to zoom, drag to look around when
/// zoomed, swipe down (when not zoomed) to close the viewer. `zoomed` lets the viewer stop paging
/// while the user pans a zoomed photo.
struct ZoomablePhoto: View {
    let image: UIImage
    @Binding var zoomed: Bool
    var onDismiss: () -> Void

    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var dragDown: CGFloat = 0
    @State private var vertical: Bool?

    var body: some View {
        GeometryReader { geo in
            Image(uiImage: image).resizable().scaledToFit()
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(scale)
                .offset(x: offset.width, y: offset.height + dragDown)
                .opacity(1 - Double(min(abs(dragDown) / 500, 0.4)))
                .contentShape(Rectangle())
                .gesture(magnify)
                .simultaneousGesture(scale > 1.01 ? pan(geo.size) : nil)
                .simultaneousGesture(scale <= 1.01 ? swipeDown : nil)
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.3)) {
                        if scale > 1.01 { reset() } else { scale = 2.5; baseScale = 2.5; zoomed = true }
                    }
                }
        }
    }

    private var magnify: some Gesture {
        MagnificationGesture()
            .onChanged { v in
                // Lock paging from the first moment of a pinch, so two fingers never slide
                // to the next photo.
                zoomed = true
                scale = min(6, max(1, baseScale * v))
            }
            .onEnded { _ in
                baseScale = scale
                if scale <= 1.01 { withAnimation(.spring(response: 0.3)) { reset() } } else { zoomed = true }
            }
    }

    private func pan(_ size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { v in
                let maxX = (scale - 1) * size.width / 2, maxY = (scale - 1) * size.height / 2
                offset = CGSize(width: min(maxX, max(-maxX, baseOffset.width + v.translation.width)),
                                height: min(maxY, max(-maxY, baseOffset.height + v.translation.height)))
            }
            .onEnded { _ in baseOffset = offset }
    }

    private var swipeDown: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                if vertical == nil { vertical = abs(v.translation.height) > abs(v.translation.width) }
                if vertical == true { dragDown = v.translation.height }
            }
            .onEnded { v in
                if vertical == true, abs(v.translation.height) > 120 || abs(v.predictedEndTranslation.height) > 300 {
                    onDismiss()
                } else {
                    withAnimation(.spring(response: 0.3)) { dragDown = 0 }
                }
                vertical = nil
            }
    }

    private func reset() {
        scale = 1; baseScale = 1; offset = .zero; baseOffset = .zero; zoomed = false
    }
}

// MARK: - Shooting info overlay

enum ExifDisplay {
    static let viewerKey = "exifOverlay"
    static let thumbsKey = "exifOnThumbs"
}

/// Lightroom-style line of ISO, shutter speed, aperture (and focal length, compensation).
struct ExifBadge: View {
    let text: String
    var compact = false

    var body: some View {
        Text(text)
            .font(compact ? .system(size: 8, weight: .semibold, design: .monospaced)
                          : .system(.caption, design: .monospaced).weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 3 : 8).padding(.vertical, compact ? 1 : 4)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: compact ? 3 : 6))
    }
}

// MARK: - Pager

/// Swipe between photos. Unlike a paging TabView, it only moves for a one-way sideways drag and
/// never while a photo is zoomed or being pinched (`locked`), so zooming can't slide to the next
/// photo. Only the photo on screen and its two neighbours are built.
struct PhotoPager<Item: Identifiable, Page: View>: View where Item.ID == String {
    let items: [Item]
    @Binding var selection: String
    @Binding var locked: Bool
    let page: (Item) -> Page

    @State private var dragX: CGFloat = 0
    @State private var horizontal: Bool?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let idx = items.firstIndex { $0.id == selection } ?? 0
            let lo = max(0, idx - 1), hi = min(items.count - 1, idx + 1)
            ZStack {
                if !items.isEmpty {
                    ForEach(Array(items[lo...hi])) { item in
                        let i = items.firstIndex { $0.id == item.id } ?? idx
                        page(item)
                            .frame(width: w, height: geo.size.height)
                            .offset(x: CGFloat(i - idx) * (w + 20) + dragX)
                    }
                }
            }
            .frame(width: w, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 15)
                    .onChanged { v in
                        if locked {
                            horizontal = false
                            if dragX != 0 { withAnimation(.spring(response: 0.25)) { dragX = 0 } }
                            return
                        }
                        if horizontal == nil { horizontal = abs(v.translation.width) > abs(v.translation.height) * 1.2 }
                        guard horizontal == true else { return }
                        var x = v.translation.width
                        if (idx == 0 && x > 0) || (idx == items.count - 1 && x < 0) { x /= 3 }
                        dragX = x
                    }
                    .onEnded { v in
                        defer { horizontal = nil }
                        guard horizontal == true, !locked else {
                            withAnimation(.spring(response: 0.3)) { dragX = 0 }
                            return
                        }
                        let t = v.translation.width, p = v.predictedEndTranslation.width
                        var next = idx
                        if (t < -w * 0.25 || p < -w * 0.5), idx < items.count - 1 { next = idx + 1 }
                        if (t > w * 0.25 || p > w * 0.5), idx > 0 { next = idx - 1 }
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
                            dragX = 0
                            selection = items[next].id
                        }
                    }
            )
        }
    }
}

// MARK: - Grid pinch

/// Pinch on a thumbnail grid to change how many photos fit across, as in the Photos app.
enum GridDensity {
    static let key = "gridColumns"
    static let steps = [2, 3, 4, 5, 7]

    static func next(_ current: Int, pinch scale: CGFloat) -> Int {
        let i = steps.firstIndex(of: current) ?? 2
        if scale > 1.15 { return steps[max(0, i - 1)] }
        if scale < 0.87 { return steps[min(steps.count - 1, i + 1)] }
        return current
    }

    /// While pinching: the step nearest to the starting count divided by the pinch scale, so the
    /// grid rearranges as the fingers move, not only when they lift.
    static func live(start: Int, scale: CGFloat) -> Int {
        let target = Double(start) / Double(max(scale, 0.05))
        return steps.min { abs(Double($0) - target) < abs(Double($1) - target) } ?? start
    }

    static func columns(_ n: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: max(1, n))
    }
}

// MARK: - Info panel

/// Shooting details, histogram and file facts for one photo.
struct PhotoInfoView: View {
    let load: () async -> (PhotoMeta, Histogram?)
    @Environment(\.dismiss) private var dismiss
    @State private var meta: PhotoMeta?
    @State private var histogram: Histogram?

    var body: some View {
        NavigationStack {
            Group {
                if let meta {
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 6) {
                                if !meta.headline.isEmpty { Text(meta.headline).font(.headline) }
                                if !meta.summary.isEmpty {
                                    Text(meta.summary).font(.system(.subheadline, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                if let histogram {
                                    HistogramView(histogram: histogram).frame(height: 90).padding(.top, 4)
                                    HStack {
                                        if histogram.clippedShadows > 0.01 {
                                            Label(tr("Mất chi tiết vùng tối %@%%", String(format: "%.0f", histogram.clippedShadows * 100)),
                                                  systemImage: "exclamationmark.triangle")
                                        }
                                        Spacer()
                                        if histogram.clippedHighlights > 0.01 {
                                            Label(tr("Cháy sáng %@%%", String(format: "%.0f", histogram.clippedHighlights * 100)),
                                                  systemImage: "exclamationmark.triangle")
                                        }
                                    }
                                    .font(.caption2).foregroundStyle(.orange)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        ForEach(meta.groups) { group in
                            Section(group.title) {
                                ForEach(group.rows) { row in
                                    LabeledContent(row.label, value: row.value)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(tr("Thông tin ảnh"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Xong")) { dismiss() } }
        }
        .presentationDetents([.medium, .large])
        .task {
            let (m, h) = await load()
            meta = m
            histogram = h
        }
    }
}

// MARK: - Denoise

/// Denoise for JPEG and HEIF photos. Shows a 100% crop from the middle so noise can be judged;
/// hold the picture to see it before. Saves a new copy ("_DN") to Photos.
struct DenoiseView: View {
    let url: URL
    let iso: Int?
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var strength: Float = 0.5
    @State private var detail: Float = 0.6
    @State private var color: Float = 0.4
    @State private var noise: NoiseAnalysis?
    @State private var measured = false
    @State private var before: UIImage?
    @State private var after: UIImage?
    @State private var holding = false
    @State private var saving = false
    @State private var message: String?
    @State private var renderTask: Task<Void, Never>?
    private let context = CIContext(options: [.cacheIntermediates: false])

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Color.black
                    if let img = holding ? before : (after ?? before) {
                        Image(uiImage: img).resizable().scaledToFit()
                    } else {
                        ProgressView().tint(.white)
                    }
                    Text(holding ? tr("TRƯỚC") : tr("SAU · 100%"))
                        .font(.caption2.bold()).padding(4).background(.black.opacity(0.6)).foregroundStyle(.white).padding(8)
                }
                .frame(maxHeight: 360)
                .onLongPressGesture(minimumDuration: 0.1, pressing: { holding = $0 }, perform: {})
                Form {
                    Section {
                        slider(tr("Mức khử nhiễu"), $strength)
                        slider(tr("Giữ chi tiết"), $detail)
                        slider(tr("Nhiễu màu"), $color)
                        HStack {
                            if let noise {
                                Text(tr("Nhiễu đo được: %@", String(format: "%.1f%%", noise.sigma * 100)))
                            } else {
                                Text(measured ? tr("Không đo được nhiễu, dùng mức theo ISO.") : tr("Đang đo nhiễu…"))
                            }
                            Spacer()
                            Button(tr("Gợi ý theo ISO")) { applyPreset() }.buttonStyle(.borderless)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    } header: {
                        Text(iso.map { "ISO \($0)" } ?? "")
                    } footer: {
                        Text(tr("Xem ở 100% một vùng giữa ảnh. Giữ ngón tay trên ảnh để so với bản trước. Bản đã khử nhiễu được lưu thành ảnh mới, ảnh gốc giữ nguyên."))
                    }
                    Section {
                        Button {
                            save()
                        } label: {
                            Label(tr("Lưu bản đã khử nhiễu vào Ảnh"), systemImage: "square.and.arrow.down")
                        }
                        .disabled(saving)
                        if saving { ProgressView() }
                        if let message { Text(message).font(.caption) }
                    }
                }
            }
            .navigationTitle(tr("Khử nhiễu"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Xong")) { dismiss() } }
        }
        .onAppear {
            applyPreset()
            measure()
        }
        .onChange(of: strength) { _ in render() }
        .onChange(of: detail) { _ in render() }
        .onChange(of: color) { _ in render() }
    }

    /// Starting values for this photo's ISO; the measured noise then sets the actual thresholds.
    private func applyPreset() {
        let p = DenoisePreset.forISO(iso ?? 6400)
        strength = max(0.3, p.strength)
        detail = p.detail
        color = p.color
        render()
    }

    private func measure() {
        let url = url, ctx = context
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> NoiseAnalysis? in
                guard let full = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
                return NoiseAnalysis.analyze(full, context: ctx)
            }.value
            noise = result
            measured = true
            if let r = result { DebugLog.note("Noise \(url.lastPathComponent): sigma \(r.sigma), thresholds \(r.thresholds)") }
            render()
        }
    }

    private func crop() -> CIImage? {
        guard let full = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
        let side: CGFloat = min(1200, min(full.extent.width, full.extent.height))
        let rect = CGRect(x: full.extent.midX - side / 2, y: full.extent.midY - side / 2, width: side, height: side)
        let c = full.cropped(to: rect)
        return c.transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }

    private func render() {
        renderTask?.cancel()
        let s = strength, d = detail, col = color, n = noise, iso = iso ?? 6400, url = url
        renderTask = Task {
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled, let c = crop() else { return }
            let ctx = context
            let (b, a) = await Task.detached(priority: .userInitiated) { () -> (UIImage?, UIImage?) in
                let out = ProDenoise.apply(c, iso: iso, strength: s, detail: d, color: col, analysis: n)
                let bi = ctx.createCGImage(c, from: c.extent).map(UIImage.init)
                let ai = ctx.createCGImage(out, from: out.extent).map(UIImage.init)
                return (bi, ai)
            }.value
            _ = url
            guard !Task.isCancelled else { return }
            before = b
            after = a
        }
    }

    private func save() {
        saving = true
        let s = strength, d = detail, col = color, n = noise, iso = iso ?? 6400, url = url, ctx = context
        Task {
            let data: Data? = await Task.detached(priority: .userInitiated) {
                guard let full = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
                let out = ProDenoise.apply(full, iso: iso, strength: s, detail: d, color: col, analysis: n)
                return RAWDeveloper.jpegData(out, context: ctx, heif: false, quality: 0.95, maxPixel: nil)
            }.value
            if let data {
                let name = url.deletingPathExtension().lastPathComponent + "_DN.jpg"
                do {
                    try await captures.addExported(data: data, name: name, sourceDate: CaptureCoordinator.exifDate(url))
                    message = tr("Đã lưu %@", name)
                } catch {
                    message = tr("Xuất lỗi: %@", error.localizedDescription)
                }
            } else {
                message = tr("Không đọc được ảnh này.")
            }
            saving = false
        }
    }

    private func slider(_ title: String, _ value: Binding<Float>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(String(format: "%.0f%%", value.wrappedValue * 100)).font(.caption.monospacedDigit())
            }
            Slider(value: value, in: 0...1)
        }
    }
}

// MARK: - Batch RAW conversion

/// Converts several RAW files at once with a profile or with settings copied from the RAW editor,
/// like a desktop RAW editor's export. Each result is saved to Photos; the RAW stays as it is.
struct RAWBatchView: View {
    let items: [CapturedItem]
    @EnvironmentObject var captures: CaptureCoordinator
    @EnvironmentObject var looks: LookStore
    @Environment(\.dismiss) private var dismiss

    @State private var profile: RAWProfile = .standard
    @State private var useCopied = RAWAdjustments.clipboard != nil
    @State private var applyStyle = false
    @State private var heif = false
    @State private var size: SaveSize = .full
    @State private var autoDenoise = true
    @State private var progress: (done: Int, total: Int)?
    @State private var result: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if RAWAdjustments.clipboard != nil {
                        Toggle(tr("Dùng thiết lập đã sao chép"), isOn: $useCopied)
                    }
                    Picker(tr("Hồ sơ màu"), selection: $profile) {
                        ForEach(RAWProfile.allCases) { Text($0.label).tag($0) }
                    }
                    .disabled(useCopied)
                    Toggle(tr("Thêm style màu đang chọn"), isOn: $applyStyle)
                } header: {
                    Text(tr("Chuyển %@ tệp RAW", "\(items.count)"))
                } footer: {
                    Text(tr("Thiết lập đã sao chép lấy từ nút Sao chép trong màn chỉnh RAW. Cân bằng trắng giữ theo từng ảnh, trừ khi bản sao chép đã đổi nó."))
                }
                Section(tr("Xuất")) {
                    Picker(tr("Định dạng"), selection: $heif) {
                        Text("JPEG").tag(false)
                        Text("HEIF").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Picker(tr("Cỡ ảnh"), selection: $size) {
                        ForEach(SaveSize.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle(tr("Khử nhiễu ảnh từ ISO 6400"), isOn: $autoDenoise)
                }
                Section {
                    if let p = progress {
                        ProgressView(value: Double(p.done), total: Double(max(p.total, 1))) {
                            Text(tr("Đang chuyển %@/%@…", "\(p.done)", "\(p.total)"))
                        }
                        Button(tr("Dừng"), role: .destructive) { task?.cancel() }
                    } else {
                        Button { start() } label: {
                            Label(tr("Chuyển và lưu vào Ảnh"), systemImage: "wand.and.stars")
                        }
                    }
                    if let result { Text(result).font(.caption) }
                }
            }
            .navigationTitle(tr("Chuyển RAW"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Xong")) { task?.cancel(); dismiss() } }
        }
    }

    private func start() {
        let list = items
        var base = useCopied ? (RAWAdjustments.clipboard ?? RAWAdjustments()) : RAWAdjustments()
        if !useCopied { base.profile = profile }
        base.applyStyle = applyStyle
        let settings = base
        let heif = heif, edge = size.longEdge, autoDenoise = autoDenoise
        result = nil
        progress = (0, list.count)
        task = Task {
            let context = CIContext(options: [.cacheIntermediates: false])
            var ok = 0
            for (i, item) in list.enumerated() {
                if Task.isCancelled { break }
                guard let url = await captures.ensureLocal(item) else { continue }
                var a = settings
                let iso = PhotoMeta.iso(of: url)
                var noise: NoiseAnalysis?
                if autoDenoise, let iso, iso >= 6400, a.denoise == 0 {
                    let p = DenoisePreset.forISO(iso)
                    a.denoise = p.strength
                    a.denoiseDetail = p.detail
                    a.denoiseColor = p.color
                    a.luminanceNR = 0
                    a.colorNR = 0.1
                    noise = RAWDeveloper.measureNoise(url: url, a, context: context)
                }
                // Decode only as large as needed: faster for small sizes.
                let scale = edge.map { Float(min(1, Double($0) / 6000)) } ?? 1
                let style: (CIImage) -> CIImage = { [looks] in looks.apply($0) }
                let data: Data? = autoreleasepool {
                    guard let img = RAWDeveloper.develop(url: url, a, scale: max(scale, 0.2), iso: iso, style: style, noise: noise) else { return nil }
                    return RAWDeveloper.jpegData(img, context: context, heif: heif, quality: 0.92, maxPixel: edge)
                }
                if let data {
                    let name = url.deletingPathExtension().lastPathComponent + (heif ? ".heic" : ".jpg")
                    if (try? await captures.addExported(data: data, name: name, sourceDate: CaptureCoordinator.exifDate(url))) != nil {
                        ok += 1
                    }
                }
                progress = (i + 1, list.count)
            }
            progress = nil
            result = tr("Đã chuyển %@/%@ tệp RAW và lưu vào Ảnh.", "\(ok)", "\(list.count)")
        }
    }
}
