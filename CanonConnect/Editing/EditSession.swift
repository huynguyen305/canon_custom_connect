import Foundation
import CoreImage
import ImageIO
import UIKit

/// One set of edits applied to one photo or to many of the same kind (all RAW, or all
/// JPEG/HEIF). The preview shows one of them; saving renders each at full size. Originals stay
/// as they are unless "Edit original" is chosen for photos in iPhone Photos.
@MainActor
final class EditSession: ObservableObject {
    let items: [CapturedItem]
    let isRaw: Bool

    /// Settings shared by all photos. White balance nil means each file's own.
    @Published var adjustments = RAWAdjustments() { didSet { if adjustments != oldValue { changed() } } }
    /// Style for JPEG photos; nil is the original.
    @Published var style: LookStore.Selection? { didSet { if style != oldValue { changed() } } }
    @Published var amount: Double = 1 { didSet { if amount != oldValue { changed() } } }
    /// Off until the user touches the denoiser: RAW files from ISO 6400 up then get the setting
    /// for their own ISO.
    @Published private(set) var ownDenoise = false

    @Published private(set) var index = 0
    @Published private(set) var url: URL?
    @Published private(set) var iso: Int?
    @Published private(set) var asShot: (kelvin: Float, tint: Float) = (5500, 0)
    @Published private(set) var preview: UIImage?
    @Published private(set) var original: UIImage?
    @Published private(set) var histogram: Histogram?
    @Published private(set) var noise: NoiseAnalysis?
    @Published private(set) var measured = false
    @Published private(set) var profileThumbs: [RAWProfile: UIImage] = [:]
    @Published private(set) var failed = false

    // 100% view for the denoiser.
    @Published private(set) var full: CIImage?
    @Published private(set) var navigator: UIImage?
    @Published private(set) var before: UIImage?
    @Published private(set) var after: UIImage?
    @Published private(set) var shownRect: CGRect = .zero
    @Published private(set) var detailBusy = false

    // Saving.
    @Published private(set) var progress: (done: Int, total: Int)?
    @Published private(set) var message: String?

    private let captures: CaptureCoordinator
    private let looks: LookStore
    private let context = CIContext(options: [.cacheIntermediates: false])
    /// Screen-size picture of a JPEG, decoded once.
    private var small: CIImage?
    private var rendering = false, renderAgain = false
    private var detailAgain: CGRect?
    private var saving: Task<Void, Never>?
    private var loadToken = UUID()

    init(items: [CapturedItem], captures: CaptureCoordinator, looks: LookStore) {
        self.items = items.filter { $0.kind != .video }
        self.captures = captures
        self.looks = looks
        isRaw = self.items.first?.kind == .raw
    }

    var item: CapturedItem? { items.indices.contains(index) ? items[index] : nil }
    var isDirty: Bool { adjustments != RAWAdjustments() || style != nil || ownDenoise }

    // MARK: Loading a photo

    func show(_ i: Int) async {
        guard items.indices.contains(i) else { return }
        let token = UUID()
        loadToken = token
        index = i
        url = nil; preview = nil; original = nil; histogram = nil; noise = nil; measured = false
        full = nil; navigator = nil; before = nil; after = nil; small = nil; profileThumbs = [:]; failed = false
        guard let file = await captures.ensureLocal(items[i]), token == loadToken else {
            if token == loadToken { failed = true }
            return
        }
        iso = PhotoMeta.iso(of: file)
        if isRaw {
            if let raw = CIRAWFilter(imageURL: file) { asShot = (raw.neutralTemperature, raw.neutralTint) }
        } else {
            let cg = await Task.detached(priority: .userInitiated) { SampleStore.loadImage(file, maxPixel: 1600) }.value
            guard token == loadToken else { return }
            guard let cg else { failed = true; return }
            small = CIImage(cgImage: cg)
            original = UIImage(cgImage: cg)
        }
        url = file
        render()
        if isRaw {
            let a = RAWAdjustments(), ctx = context
            let n = await Task.detached(priority: .utility) { RAWDeveloper.measureNoise(url: file, a, context: ctx) }.value
            guard token == loadToken else { return }
            noise = n
            measured = true
            render()
        }
    }

    // MARK: Values

    /// The settings as used for one photo.
    private func resolved(iso: Int?) -> RAWAdjustments {
        var a = adjustments
        if isRaw, !ownDenoise, let iso, iso >= 6400 {
            let p = DenoisePreset.forISO(iso)
            a.denoise = p.strength; a.denoiseDetail = p.detail; a.denoiseColor = p.color
            // Core Image's own noise reduction is turned down so detail isn't smeared twice.
            a.luminanceNR = 0; a.colorNR = 0.1
        }
        return a
    }

    /// What the denoise sliders show for the photo on screen.
    var shownDenoise: DenoisePreset {
        let a = resolved(iso: iso)
        return DenoisePreset(strength: a.denoise, detail: a.denoiseDetail, color: a.denoiseColor)
    }

    func setDenoise(_ p: DenoisePreset) {
        ownDenoise = true
        var a = adjustments
        a.denoise = p.strength; a.denoiseDetail = p.detail; a.denoiseColor = p.color
        if isRaw, p.strength > 0 { a.luminanceNR = 0; a.colorNR = 0.1 }
        if a == adjustments { changed() } else { adjustments = a }
    }

    func suggestDenoise() { setDenoise(DenoisePreset.forISO(iso ?? 6400)) }

    var canPaste: Bool { isRaw && RAWAdjustments.clipboard != nil }
    func copy() { RAWAdjustments.clipboard = resolved(iso: iso) }
    func paste() {
        guard let a = RAWAdjustments.clipboard else { return }
        ownDenoise = true
        adjustments = a
    }

    func reset() {
        ownDenoise = false
        style = nil
        amount = 1
        adjustments = RAWAdjustments()
        changed()
    }

    func autoTone() {
        guard let url else { return }
        let a = resolved(iso: iso), iso = iso, ctx = context, mine = adjustments
        Task {
            let out: RAWAdjustments? = await Task.detached(priority: .userInitiated) {
                RAWDeveloper.develop(url: url, a, scale: 0.15, iso: iso, style: nil).map { RAWDeveloper.autoTone($0, base: mine, context: ctx) }
            }.value
            if let out { adjustments = out }
        }
    }

    private func changed() {
        render()
        if full != nil, !shownRect.isEmpty { renderDetail(shownRect) }
    }

    /// The chosen style as a plain function that can run off the main thread.
    private func styleStep() -> ((CIImage) -> CIImage)? {
        let filter = isRaw ? looks.filter() : style.flatMap { looks.filter(for: $0, strength: amount) }
        guard let filter = filter?.copy() as? CIFilter else { return nil }
        return { img in
            filter.setValue(img, forKey: kCIInputImageKey)
            return filter.outputImage ?? img
        }
    }

    // MARK: Preview

    /// Newer requests while one runs collapse into one more render at the end.
    private func render() {
        guard let url else { return }
        if rendering { renderAgain = true; return }
        rendering = true
        renderAgain = false
        let a = resolved(iso: iso), iso = iso, n = noise, step = styleStep(), ctx = context, token = loadToken
        let raw = isRaw, small = small, wantOriginal = original == nil, wantProfiles = raw && profileThumbs.isEmpty
        Task {
            let out: (CGImage?, CGImage?) = await Task.detached(priority: .userInitiated) { () -> (CGImage?, CGImage?) in
                autoreleasepool {
                    var img: CIImage?
                    var plain: CGImage?
                    if raw {
                        img = RAWDeveloper.develop(url: url, a, scale: 0.25, iso: iso, style: step, noise: n)
                        if wantOriginal, let p = RAWDeveloper.develop(url: url, RAWAdjustments(), scale: 0.25, iso: nil, style: nil) {
                            plain = ctx.createCGImage(p, from: p.extent)
                        }
                    } else if let small {
                        img = step?(small) ?? small
                    }
                    return (img.flatMap { ctx.createCGImage($0, from: $0.extent) }, plain)
                }
            }.value
            rendering = false
            guard token == loadToken else { render(); return }
            if let cg = out.0 {
                preview = UIImage(cgImage: cg)
                histogram = Histogram(cg)
            } else {
                failed = true
            }
            if let cg = out.1 { original = UIImage(cgImage: cg) }
            if renderAgain { render() } else if wantProfiles { makeProfileThumbs(url, token) }
        }
    }

    private func makeProfileThumbs(_ url: URL, _ token: UUID) {
        let ctx = context
        Task {
            for p in RAWProfile.allCases {
                guard token == loadToken else { return }
                let cg: CGImage? = await Task.detached(priority: .utility) {
                    autoreleasepool {
                        var a = RAWAdjustments()
                        a.profile = p
                        guard let img = RAWDeveloper.develop(url: url, a, scale: 0.05, iso: nil, style: nil) else { return nil }
                        return ctx.createCGImage(img, from: img.extent)
                    }
                }.value
                if token == loadToken, let cg { profileThumbs[p] = UIImage(cgImage: cg) }
            }
        }
    }

    // MARK: 100% view

    /// Decodes the whole photo once; panning then only filters the area on screen.
    func openDetail() async {
        guard full == nil, let url else { return }
        let token = loadToken, raw = isRaw, ctx = context
        let a = resolved(iso: iso)
        let out: (CIImage, UIImage?)? = await Task.detached(priority: .userInitiated) { () -> (CIImage, UIImage?)? in
            autoreleasepool {
                var image: CIImage?
                if raw {
                    if let d = RAWDeveloper.develop(url: url, a, scale: 1, iso: nil, style: nil, decodeOnly: true),
                       let cg = ctx.createCGImage(d, from: d.extent) { image = CIImage(cgImage: cg) }
                } else {
                    image = Self.decode(url, context: ctx)
                }
                guard let img = image, img.extent.width > 0 else { return nil }
                let e = img.extent, k = 240 / max(e.width, e.height)
                let t = CGAffineTransform(scaleX: k, y: k)
                let nav = ctx.createCGImage(img.transformed(by: t), from: e.applying(t).integral)
                return (img, nav.map { UIImage(cgImage: $0) })
            }
        }.value
        guard token == loadToken else { return }
        guard let out else { measured = true; failed = true; return }
        full = out.0
        navigator = out.1
        if noise == nil {
            let img = out.0
            let n = await Task.detached(priority: .userInitiated) { NoiseAnalysis.analyze(img, context: ctx) }.value
            guard token == loadToken else { return }
            noise = n
            measured = true
        }
        if !shownRect.isEmpty { renderDetail(shownRect) }
    }

    /// Full-size decode with ImageIO (8-bit, upright), with Core Image as a second way in.
    nonisolated private static func decode(_ url: URL, context: CIContext) -> CIImage? {
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) {
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
            let up = CIImage(cgImage: cg).oriented(forExifOrientation: orientation)
            return up.transformed(by: CGAffineTransform(translationX: -up.extent.minX, y: -up.extent.minY))
        }
        guard let file = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]),
              let cg = context.createCGImage(file, from: file.extent) else { return nil }
        return CIImage(cgImage: cg)
    }

    func renderDetail(_ wanted: CGRect) {
        guard let src = full else { shownRect = wanted; return }
        if detailBusy { detailAgain = wanted; return }
        let rect = wanted.intersection(src.extent).integral
        guard !rect.isEmpty else { return }
        detailBusy = true
        detailAgain = nil
        let a = resolved(iso: iso), iso = iso ?? 6400, n = noise, step = styleStep(), ctx = context, raw = isRaw, token = loadToken
        Task {
            let out: (UIImage?, UIImage?) = await Task.detached(priority: .userInitiated) { () -> (UIImage?, UIImage?) in
                autoreleasepool {
                    func finish(_ i: CIImage) -> CIImage {
                        guard raw else { return step?(i) ?? i }
                        let f = RAWDeveloper.finish(i, a)
                        return a.applyStyle ? (step?(f) ?? f) : f
                    }
                    let clean = a.denoise > 0
                        ? ProDenoise.apply(src, iso: iso, strength: a.denoise, detail: a.denoiseDetail, color: a.denoiseColor, analysis: n)
                        : src
                    return (ctx.createCGImage(finish(src), from: rect).map { UIImage(cgImage: $0) },
                            ctx.createCGImage(finish(clean), from: rect).map { UIImage(cgImage: $0) })
                }
            }.value
            detailBusy = false
            guard token == loadToken else { return }
            before = out.0
            after = out.1
            shownRect = rect
            if let next = detailAgain { renderDetail(next) }
        }
    }

    // MARK: Saving

    /// Photos that "Edit original" can change.
    var editableOriginals: Int { isRaw ? 0 : items.filter { $0.assetID != nil }.count }

    func save(heif: Bool, size: SaveSize, inPlace: Bool, done: @escaping (String) -> Void) {
        guard progress == nil, !items.isEmpty else { return }
        progress = (0, items.count)
        message = nil
        if ownDenoise, adjustments.denoise > 0 {
            DenoisePreset(strength: adjustments.denoise, detail: adjustments.denoiseDetail, color: adjustments.denoiseColor).remember()
        }
        saving = Task {
            let text = inPlace && !isRaw ? await saveInPlace() : await saveCopies(heif: heif, edge: isRaw ? size.longEdge : nil)
            progress = nil
            message = text.line
            if text.ok { done(text.line) }
        }
    }

    func stop() { saving?.cancel() }

    private func saveCopies(heif: Bool, edge: Int?) async -> (line: String, ok: Bool) {
        var saved = 0
        let raw = isRaw, ctx = context, styled = style != nil
        for (i, item) in items.enumerated() {
            if Task.isCancelled { break }
            if let file = await captures.ensureLocal(item) {
                let iso = PhotoMeta.iso(of: file)
                let a = resolved(iso: iso), step = styleStep()
                let known = i == index ? noise : nil
                let data: Data? = await Task.detached(priority: .userInitiated) {
                    autoreleasepool { () -> Data? in
                        if raw {
                            let n = a.denoise > 0 ? (known ?? RAWDeveloper.measureNoise(url: file, a, context: ctx)) : nil
                            // Decoded only as large as needed: faster for small sizes.
                            let scale = edge.map { max(Float(0.2), Float(min(1, Double($0) / 6000))) } ?? 1
                            guard let img = RAWDeveloper.develop(url: file, a, scale: scale, iso: iso, style: step, noise: n) else { return nil }
                            return RAWDeveloper.jpegData(img, context: ctx, heif: heif, quality: 0.95, maxPixel: edge)
                        }
                        guard var img = CIImage(contentsOf: file, options: [.applyOrientationProperty: true]) else { return nil }
                        img = Self.edit(img, a, iso: iso, step: step, context: ctx)
                        return RAWDeveloper.jpegData(img, context: ctx, heif: false, quality: 0.95, maxPixel: nil)
                    }
                }.value
                if let data {
                    let end = raw ? (heif ? "_edit.heic" : "_edit.jpg") : styled ? "_style.jpg" : "_DN.jpg"
                    let name = (item.name as NSString).deletingPathExtension + end
                    do {
                        try await captures.addExported(data: data, name: name, sourceDate: CaptureCoordinator.exifDate(file) ?? item.date)
                        saved += 1
                    } catch {
                        DebugLog.note("Edit: saving \(name) failed: \(error.localizedDescription)")
                    }
                }
            }
            progress = (i + 1, items.count)
        }
        return (tr("Đã lưu %@/%@ ảnh. Ảnh gốc giữ nguyên.", "\(saved)", "\(items.count)"), saved > 0)
    }

    /// One iOS question for all of them. Photos keeps the originals; Revert brings them back.
    private func saveInPlace() async -> (line: String, ok: Bool) {
        var jobs: [PhotoEditor.Job] = []
        for item in items {
            guard let id = item.assetID else { continue }
            let iso = await captures.ensureLocal(item).flatMap { PhotoMeta.iso(of: $0) }
            let a = resolved(iso: iso), step = styleStep()
            jobs.append(PhotoEditor.Job(assetID: id, label: style?.name ?? "Denoise") { img in
                Self.edit(img, a, iso: iso, step: step, context: CIContext(options: [.cacheIntermediates: false]))
            })
        }
        guard !Task.isCancelled else { return (tr("Đã dừng."), false) }
        do {
            let ids = try await PhotoEditor.applyInPlace(jobs) { [weak self] done, total in
                Task { @MainActor in if self?.progress != nil { self?.progress = (done, total) } }
            }
            captures.didEditInPlace(ids)
            return (tr("Đã sửa %@/%@ ảnh gốc. Hoàn nguyên được trong app Ảnh.", "\(ids.count)", "\(items.count)"), !ids.isEmpty)
        } catch {
            return (tr("Chưa sửa ảnh gốc: %@", error.localizedDescription), false)
        }
    }

    /// The JPEG steps: clean first, then the style. A photo without noise skips the cleaning.
    nonisolated private static func edit(_ input: CIImage, _ a: RAWAdjustments, iso: Int?, step: ((CIImage) -> CIImage)?,
                                         context: CIContext) -> CIImage {
        var img = input
        if a.denoise > 0 {
            let n = NoiseAnalysis.analyze(img, context: context)
            if n?.isClean != true {
                img = ProDenoise.apply(img, iso: iso ?? 6400, strength: a.denoise, detail: a.denoiseDetail, color: a.denoiseColor, analysis: n)
            }
        }
        return step?(img) ?? img
    }
}
