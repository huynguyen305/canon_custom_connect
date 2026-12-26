import SwiftUI
import CoreImage
import ImageIO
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

/// Denoise for JPEG and HEIF photos. Shows the photo at 100%, which can be dragged around (or
/// moved with the small navigator) while the visible area is filtered live; hold Before to
/// compare. Saves a new copy ("_DN") to Photos.
struct DenoiseView: View {
    let url: URL
    let iso: Int?
    /// The photo in the library, so a missing file can be copied from Photos again.
    var item: CapturedItem? = nil
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    @State private var strength: Float = 0.5
    @State private var detail: Float = 0.5
    @State private var color: Float = 0.4
    @State private var noise: NoiseAnalysis?
    @State private var measured = false
    @State private var source: CIImage?
    @State private var navigator: UIImage?
    /// Centre of the view in image pixels (Core Image coordinates, y up).
    @State private var center: CGPoint = .zero
    @State private var dragStart: CGPoint?
    @State private var viewSize: CGSize = .zero
    @State private var before: UIImage?
    @State private var after: UIImage?
    @State private var shownRect: CGRect = .zero
    @State private var holding = false
    @State private var rendering = false
    @State private var pending = false
    @State private var saving = false
    @State private var message: String?
    @AppStorage(PhotoEditor.modeKey) private var inPlace = false
    private let context = CIContext(options: [.cacheIntermediates: false])

    /// The photo is in iPhone Photos, so it can be edited in place.
    private var canEditInPlace: Bool { item?.assetID != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                    .frame(height: 380)
                Form {
                    Section {
                        slider(tr("Mức khử nhiễu"), $strength)
                        slider(tr("Giữ chi tiết"), $detail)
                        slider(tr("Nhiễu màu"), $color)
                        HStack {
                            if let noise {
                                Text(tr("Nhiễu đo được (mịn / thô): %@", String(format: "%.2f%% / %.2f%%", noise.sigma * 100, noise.coarse * 100)))
                            } else {
                                Text(measured ? tr("Không đo được nhiễu, dùng mức theo ISO.") : tr("Đang đo nhiễu…"))
                            }
                            Spacer()
                            Button(tr("Gợi ý theo ISO")) { applyPreset() }.buttonStyle(.borderless)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        if noise?.isClean == true {
                            Text(tr("Ảnh này gần như không có nhiễu, nên app giữ nguyên ảnh."))
                                .font(.caption).foregroundStyle(.orange)
                        }
                    } header: {
                        Text(iso.map { "ISO \($0)" } ?? "")
                    } footer: {
                        Text(tr("Ảnh hiện ở 100%. Kéo để xem vùng khác, chạm vào hình nhỏ ở góc để nhảy tới, giữ nút Trước để so. Bản đã khử nhiễu được lưu thành ảnh mới, ảnh gốc giữ nguyên."))
                    }
                    Section {
                        if canEditInPlace {
                            Picker(tr("Cách lưu"), selection: $inPlace) {
                                Text(tr("Lưu ảnh mới")).tag(false)
                                Text(tr("Sửa ảnh gốc")).tag(true)
                            }
                            .pickerStyle(.segmented)
                        }
                        Button {
                            save()
                        } label: {
                            Label(inPlace && canEditInPlace ? tr("Áp vào ảnh gốc") : tr("Lưu bản đã khử nhiễu vào Ảnh"),
                                  systemImage: inPlace && canEditInPlace ? "checkmark.circle" : "square.and.arrow.down")
                        }
                        .disabled(saving || source == nil)
                        if saving { ProgressView() }
                        if let message { Text(message).font(.caption) }
                        if source == nil, measured {
                            Button(tr("Thử lại")) { Task { await load() } }
                        }
                    } footer: {
                        if canEditInPlace {
                            Text(inPlace ? tr("Ảnh trong Ảnh của iPhone được thay bằng bản đã khử nhiễu, như khi sửa trong app Ảnh. iOS hỏi trước khi cho sửa. Muốn lấy lại bản gốc: mở ảnh trong app Ảnh, Sửa, Hoàn nguyên.")
                                         : tr("Bản đã khử nhiễu được lưu thành ảnh mới; ảnh gốc giữ nguyên."))
                        }
                    }
                }
            }
            .navigationTitle(tr("Khử nhiễu"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Xong")) { dismiss() } }
        }
        .task { await load() }
        .onChange(of: strength) { _ in render() }
        .onChange(of: detail) { _ in render() }
        .onChange(of: color) { _ in render() }
    }

    // MARK: Preview

    private var preview: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black
                if let img = holding ? before : (after ?? before) {
                    let view = viewRect
                    Image(uiImage: img)
                        .resizable()
                        .frame(width: shownRect.width / displayScale, height: shownRect.height / displayScale)
                        .offset(x: (shownRect.minX - view.minX) / displayScale,
                                y: (view.maxY - shownRect.maxY) / displayScale)
                } else {
                    ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { v in
                    let start = dragStart ?? center
                    if dragStart == nil { dragStart = center }
                    move(to: CGPoint(x: start.x - v.translation.width * displayScale,
                                     y: start.y + v.translation.height * displayScale))
                }
                .onEnded { _ in dragStart = nil })
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    Text(holding ? tr("TRƯỚC") : tr("SAU · 100%"))
                    if rendering { ProgressView().controlSize(.mini).tint(.white) }
                }
                .font(.caption2.bold()).padding(4).background(.black.opacity(0.6)).foregroundStyle(.white).padding(8)
            }
            .overlay(alignment: .topTrailing) { navigatorView.padding(8) }
            .overlay(alignment: .bottomTrailing) {
                Text(tr("Trước"))
                    .font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 6)
                    .background(holding ? Color.accentColor : Color.black.opacity(0.6), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(8)
                    .onLongPressGesture(minimumDuration: 0, maximumDistance: 40, pressing: { holding = $0 }, perform: {})
            }
            .onAppear { setViewSize(geo.size) }
            .onChange(of: geo.size) { setViewSize($0) }
        }
    }

    @ViewBuilder
    private var navigatorView: some View {
        if let navigator, let src = source {
            let e = src.extent
            let w: CGFloat = 96
            let h = w * e.height / max(e.width, 1)
            let v = viewRect.intersection(e)
            ZStack(alignment: .topLeading) {
                Image(uiImage: navigator).resizable().frame(width: w, height: h)
                Rectangle().stroke(Color.white, lineWidth: 1.5)
                    .frame(width: max(4, v.width / e.width * w), height: max(4, v.height / e.height * h))
                    .offset(x: (v.minX - e.minX) / e.width * w, y: (e.maxY - v.maxY) / e.height * h)
            }
            .frame(width: w, height: h)
            .border(Color.white.opacity(0.5), width: 0.5)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                move(to: CGPoint(x: e.minX + g.location.x / w * e.width,
                                 y: e.maxY - g.location.y / h * e.height))
            })
        }
    }

    /// The image area the preview shows at 100% (one image pixel per screen pixel).
    private var viewRect: CGRect {
        let w = viewSize.width * displayScale, h = viewSize.height * displayScale
        guard let e = source?.extent else { return CGRect(x: 0, y: 0, width: w, height: h) }
        func axis(_ c: CGFloat, _ size: CGFloat, _ lo: CGFloat, _ len: CGFloat) -> CGFloat {
            if len <= size { return lo - (size - len) / 2 }
            return min(max(c - size / 2, lo), lo + len - size)
        }
        return CGRect(x: axis(center.x, w, e.minX, e.width), y: axis(center.y, h, e.minY, e.height), width: w, height: h).integral
    }

    private func setViewSize(_ s: CGSize) {
        guard s != viewSize, s.width > 0 else { return }
        viewSize = s
        render()
    }

    private func move(to p: CGPoint) {
        guard let e = source?.extent else { return }
        center = CGPoint(x: min(max(p.x, e.minX), e.maxX), y: min(max(p.y, e.minY), e.maxY))
        render()
    }

    // MARK: Work

    private func load() async {
        applyPresetValues()
        message = nil
        let url = url, ctx = context
        // Decoded once and kept in memory, so panning only has to filter the visible area. A file
        // that is still being copied from Photos can fail at first, so it is tried a few times.
        var loaded: (CIImage, UIImage?)?
        for attempt in 1...4 {
            loaded = await Task.detached(priority: .userInitiated) { Self.decode(url, context: ctx) }.value
            if loaded != nil { break }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
            let exists = FileManager.default.fileExists(atPath: url.path)
            DebugLog.note("Denoise: can't decode \(url.lastPathComponent) (try \(attempt), exists \(exists), \(size) bytes)")
            if !exists, let item { _ = await captures.ensureLocal(item) }
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
        guard let loaded else {
            measured = true
            message = tr("Không đọc được ảnh này.")
            return
        }
        let (img, thumb) = loaded
        source = img
        navigator = thumb
        center = CGPoint(x: img.extent.midX, y: img.extent.midY)
        render()
        let result = await Task.detached(priority: .userInitiated) { NoiseAnalysis.analyze(img, context: ctx) }.value
        noise = result
        measured = true
        if let r = result { DebugLog.note("Noise \(url.lastPathComponent): fine \(r.sigma), coarse \(r.coarse)") }
        render()
    }

    /// Full-size decode with ImageIO (8-bit, upright), with Core Image as a second way in.
    private static func decode(_ url: URL, context: CIContext) -> (CIImage, UIImage?)? {
        var image: CIImage?
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) {
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
            let upright = CIImage(cgImage: cg).oriented(forExifOrientation: orientation)
            image = upright.transformed(by: CGAffineTransform(translationX: -upright.extent.minX, y: -upright.extent.minY))
        } else if let file = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
                  let cg = context.createCGImage(file, from: file.extent) {
            image = CIImage(cgImage: cg)
        }
        guard let img = image, img.extent.width > 0 else { return nil }
        let e = img.extent
        let k = 240 / max(e.width, e.height)
        let small = context.createCGImage(img.transformed(by: CGAffineTransform(scaleX: k, y: k)),
                                          from: e.applying(CGAffineTransform(scaleX: k, y: k)).integral)
        return (img, small.map(UIImage.init))
    }

    private func applyPresetValues() {
        let p = DenoisePreset.forISO(iso ?? 6400)
        strength = p.strength
        detail = p.detail
        color = p.color
    }

    /// Starting values for this photo's ISO; the measured noise sets how hard the filter works.
    private func applyPreset() {
        applyPresetValues()
        render()
    }

    /// Renders the visible area. While a render runs, newer requests collapse into one that
    /// starts as soon as it ends, so dragging and sliders stay responsive.
    private func render() {
        guard let src = source, viewSize.width > 0 else { return }
        if rendering { pending = true; return }
        rendering = true
        pending = false
        let rect = viewRect.intersection(src.extent)
        guard !rect.isEmpty else { rendering = false; return }
        let s = strength, d = detail, col = color, n = noise, iso = iso ?? 6400, ctx = context
        Task {
            let (b, a) = await Task.detached(priority: .userInitiated) { () -> (UIImage?, UIImage?) in
                let out = ProDenoise.apply(src, iso: iso, strength: s, detail: d, color: col, analysis: n)
                let bi = ctx.createCGImage(src, from: rect).map(UIImage.init)
                let ai = ctx.createCGImage(out, from: rect).map(UIImage.init)
                return (bi, ai)
            }.value
            before = b
            after = a
            shownRect = rect
            rendering = false
            if pending { render() }
        }
    }

    private func save() {
        guard let src = source else { return }
        saving = true
        DenoisePreset(strength: strength, detail: detail, color: color).remember()
        let s = strength, d = detail, col = color, n = noise, iso = iso ?? 6400, url = url, ctx = context
        if inPlace, let id = item?.assetID {
            Task {
                do {
                    let job = PhotoEditor.Job(assetID: id, label: "Denoise") { img in
                        ProDenoise.apply(img, iso: iso, strength: s, detail: d, color: col, analysis: n)
                    }
                    let changed = try await PhotoEditor.applyInPlace([job])
                    captures.didEditInPlace(changed)
                    message = changed.isEmpty ? tr("Không sửa được ảnh này.") : tr("Đã áp vào ảnh gốc. Hoàn nguyên được trong app Ảnh.")
                } catch {
                    message = tr("Chưa sửa ảnh gốc: %@", error.localizedDescription)
                }
                saving = false
            }
            return
        }
        Task {
            let data: Data? = await Task.detached(priority: .userInitiated) {
                let out = ProDenoise.apply(src, iso: iso, strength: s, detail: d, color: col, analysis: n)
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

// MARK: - Batch denoise

/// Denoises several photos at once. Each photo is measured first, so the same settings work
/// on clean and noisy photos alike. Recommended: the starting values for each photo's ISO.
/// Last used: the settings last saved from the denoise screen.
struct DenoiseBatchView: View {
    let items: [CapturedItem]
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var useLast = false
    @AppStorage(PhotoEditor.modeKey) private var inPlace = false
    @State private var progress: (done: Int, total: Int)?
    @State private var result: String?
    @State private var task: Task<Void, Never>?

    private let last = DenoisePreset.lastUsed

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(tr("Thiết lập"), selection: $useLast) {
                        Text(tr("Gợi ý theo ISO")).tag(false)
                        Text(tr("Lần dùng gần nhất")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(last == nil)
                    Picker(tr("Cách lưu"), selection: $inPlace) {
                        Text(tr("Lưu ảnh mới")).tag(false)
                        Text(tr("Sửa ảnh gốc")).tag(true)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(tr("Khử nhiễu %@ ảnh", "\(items.count)"))
                } footer: {
                    if let last {
                        Text(tr("Lần gần nhất: mức %@, giữ chi tiết %@, nhiễu màu %@. App đo nhiễu từng ảnh trước, ảnh gần như sạch được giữ nguyên.",
                                pct(last.strength), pct(last.detail), pct(last.color)))
                    } else {
                        Text(tr("Chưa có thiết lập nào được lưu từ màn Khử nhiễu, nên dùng mức gợi ý theo ISO của từng ảnh. App đo nhiễu từng ảnh trước, ảnh gần như sạch được giữ nguyên."))
                    }
                }
                Section {
                    if let p = progress {
                        ProgressView(value: Double(p.done), total: Double(max(p.total, 1))) {
                            Text(tr("Đang khử nhiễu %@/%@…", "\(p.done)", "\(p.total)"))
                        }
                        Button(tr("Dừng"), role: .destructive) { task?.cancel() }
                    } else {
                        Button { start() } label: {
                            Label(tr("Khử nhiễu và lưu vào Ảnh"), systemImage: "sparkles")
                        }
                    }
                    if let result { Text(result).font(.caption) }
                }
            }
            .navigationTitle(tr("Khử nhiễu"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Xong")) { task?.cancel(); dismiss() } }
        }
    }

    private func pct(_ v: Float) -> String { String(format: "%.0f%%", v * 100) }

    /// Edits the photos kept in iPhone Photos in place (one iOS confirmation for all); photos
    /// only in the app and RAW files are saved as new photos as usual.
    private func startInPlace(_ list: [CapturedItem], chosen: DenoisePreset?) {
        let editable = list.filter { $0.assetID != nil && $0.kind != .raw }
        let others = list.filter { $0.assetID == nil || $0.kind == .raw }
        task = Task {
            var jobs: [PhotoEditor.Job] = []
            for item in editable {
                guard let id = item.assetID else { continue }
                let url = await captures.ensureLocal(item)
                let iso = url.flatMap { PhotoMeta.iso(of: $0) } ?? 6400
                let p = chosen ?? DenoisePreset.forISO(iso)
                jobs.append(PhotoEditor.Job(assetID: id, label: "Denoise") { img in
                    let ctx = CIContext(options: [.cacheIntermediates: false])
                    let n = NoiseAnalysis.analyze(img, context: ctx)
                    if n?.isClean == true { return nil }
                    return ProDenoise.apply(img, iso: iso, strength: p.strength, detail: p.detail, color: p.color, analysis: n)
                })
            }
            var changed: [String] = []
            do {
                changed = try await PhotoEditor.applyInPlace(jobs) { done, total in progress = (done, list.count) }
                captures.didEditInPlace(changed)
            } catch {
                result = tr("Chưa sửa ảnh gốc: %@", error.localizedDescription)
            }
            progress = nil
            var line = tr("Đã áp khử nhiễu vào %@ ảnh gốc.", "\(changed.count)")
            if editable.count > changed.count { line += " " + tr("%@ ảnh gần như không có nhiễu hoặc không sửa được.", "\(editable.count - changed.count)") }
            if !others.isEmpty { line += " " + tr("%@ ảnh không nằm trong Ảnh của iPhone hoặc là RAW, hãy dùng Lưu ảnh mới cho chúng.", "\(others.count)") }
            if result == nil { result = line }
        }
    }

    private func start() {
        // A RAW whose JPEG twin is also selected is the same shot: denoise the JPEG only.
        let jpegBases = Set(items.filter { $0.kind != .raw }.map { ($0.name as NSString).deletingPathExtension })
        let list = items.filter { $0.kind != .raw || !jpegBases.contains(($0.name as NSString).deletingPathExtension) }
        let chosen = useLast ? last : nil
        result = nil
        progress = (0, list.count)
        if inPlace {
            startInPlace(list, chosen: chosen)
            return
        }
        task = Task {
            let context = CIContext(options: [.cacheIntermediates: false])
            var ok = 0, clean = 0
            for (i, item) in list.enumerated() {
                if Task.isCancelled { break }
                guard let url = await captures.ensureLocal(item) else { continue }
                let iso = PhotoMeta.iso(of: url)
                let p = chosen ?? DenoisePreset.forISO(iso ?? 6400)
                let isRaw = item.kind == .raw
                let outcome: (Data?, Bool) = await Task.detached(priority: .userInitiated) { () -> (Data?, Bool) in
                    autoreleasepool { () -> (Data?, Bool) in
                        if isRaw {
                            var a = RAWAdjustments()
                            a.denoise = p.strength
                            a.denoiseDetail = p.detail
                            a.denoiseColor = p.color
                            a.luminanceNR = 0
                            a.colorNR = 0.1
                            let n = RAWDeveloper.measureNoise(url: url, a, context: context)
                            guard let img = RAWDeveloper.develop(url: url, a, scale: 1, iso: iso, style: nil, noise: n) else { return (nil, false) }
                            return (RAWDeveloper.jpegData(img, context: context, heif: false, quality: 0.95, maxPixel: nil), n?.isClean == true)
                        }
                        guard let img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return (nil, false) }
                        let n = NoiseAnalysis.analyze(img, context: context)
                        if n?.isClean == true { return (nil, true) }
                        let out = ProDenoise.apply(img, iso: iso ?? 6400, strength: p.strength, detail: p.detail, color: p.color, analysis: n)
                        return (RAWDeveloper.jpegData(out, context: context, heif: false, quality: 0.95, maxPixel: nil), false)
                    }
                }.value
                if outcome.1 && !isRaw { clean += 1 }
                if let data = outcome.0 {
                    let name = url.deletingPathExtension().lastPathComponent + "_DN.jpg"
                    if (try? await captures.addExported(data: data, name: name, sourceDate: CaptureCoordinator.exifDate(url))) != nil {
                        ok += 1
                    }
                }
                progress = (i + 1, list.count)
            }
            progress = nil
            result = clean > 0
                ? tr("Đã lưu %@ ảnh khử nhiễu vào Ảnh. %@ ảnh gần như không có nhiễu nên được bỏ qua.", "\(ok)", "\(clean)")
                : tr("Đã lưu %@ ảnh khử nhiễu vào Ảnh.", "\(ok)")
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
