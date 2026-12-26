import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit

// MARK: - Profiles

/// Starting looks for a RAW file, like the camera-matching profiles in desktop RAW editors.
/// Applied right after the RAW is decoded, before the user's sliders.
enum RAWProfile: String, CaseIterable, Identifiable, Codable {
    case standard, neutral, faithful, vivid, portrait, landscape, monochrome
    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: return tr("Chuẩn")
        case .neutral: return tr("Trung tính")
        case .faithful: return tr("Trung thực")
        case .vivid: return tr("Rực rỡ")
        case .portrait: return tr("Chân dung")
        case .landscape: return tr("Phong cảnh")
        case .monochrome: return tr("Đơn sắc")
        }
    }

    /// (contrast, saturation, vibrance) added before the user's own values.
    var tone: (contrast: Float, saturation: Float, vibrance: Float) {
        switch self {
        case .standard: return (0.08, 1.05, 0.05)
        case .neutral: return (-0.08, 0.9, 0)
        case .faithful: return (0, 1, 0)
        case .vivid: return (0.18, 1.22, 0.2)
        case .portrait: return (0.02, 0.95, 0.12)
        case .landscape: return (0.14, 1.15, 0.25)
        case .monochrome: return (0.12, 0, 0)
        }
    }
}

// MARK: - Settings

/// Every RAW setting the app knows. Codable so settings can be copied from one photo and pasted
/// onto others, or used for a batch conversion.
struct RAWAdjustments: Equatable, Codable {
    var profile: RAWProfile = .standard
    var exposure: Float = 0          // EV
    /// nil keeps the camera's white balance for each file (useful for batches).
    var temperature: Float? = nil    // K
    var tint: Float? = nil
    var contrast: Float = 0          // -1...1
    var highlights: Float = 0        // -1...0 recovers
    var shadows: Float = 0           // 0...1 lifts
    var whites: Float = 0            // -1...1
    var blacks: Float = 0            // -1...1
    var clarity: Float = 0           // 0...1 local contrast
    var saturation: Float = 1
    var vibrance: Float = 0
    var sharpness: Float = 0.5
    var luminanceNR: Float = 0.2
    var colorNR: Float = 0.2
    /// The app's own multi-scale denoise, 0 = off. See `ProDenoise`.
    var denoise: Float = 0
    var denoiseDetail: Float = 0.5
    var denoiseColor: Float = 0.3
    var lensCorrection = true
    /// Adds the colour style chosen in the Style tab on top.
    var applyStyle = false
    /// Five-point tone curve, y values for x = 0, 0.25, 0.5, 0.75, 1.
    var curve: [Float] = [0, 0.25, 0.5, 0.75, 1]

    static let clipboardKey = "rawClipboard"

    /// Settings copied with "Copy settings", shared across RAW files.
    static var clipboard: RAWAdjustments? {
        get {
            guard let data = UserDefaults.standard.data(forKey: clipboardKey) else { return nil }
            return try? JSONDecoder().decode(RAWAdjustments.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: clipboardKey)
            } else {
                UserDefaults.standard.removeObject(forKey: clipboardKey)
            }
        }
    }
}

// MARK: - Developing

/// RAW development with Core Image's RAW engine (CIRAWFilter, iOS 15+; Apple lists the EOS RP).
enum RAWDeveloper {
    static func develop(url: URL, _ a: RAWAdjustments, scale: Float, iso: Int?, style: ((CIImage) -> CIImage)?,
                        noise: NoiseAnalysis? = nil, decodeOnly: Bool = false) -> CIImage? {
        guard let raw = CIRAWFilter(imageURL: url) else { return nil }
        raw.scaleFactor = scale
        raw.exposure = a.exposure
        if let t = a.temperature { raw.neutralTemperature = t }
        if let t = a.tint { raw.neutralTint = t }
        raw.sharpnessAmount = a.sharpness
        raw.luminanceNoiseReductionAmount = a.luminanceNR
        raw.colorNoiseReductionAmount = a.colorNR
        raw.contrastAmount = a.contrast + a.profile.tone.contrast
        if raw.isLensCorrectionSupported { raw.isLensCorrectionEnabled = a.lensCorrection }
        guard let decoded = raw.outputImage else { return nil }
        var img = decoded
        if decodeOnly { return img }

        if a.denoise > 0 {
            img = ProDenoise.apply(img, iso: iso ?? 6400, strength: a.denoise, detail: a.denoiseDetail,
                                   color: a.denoiseColor, analysis: noise, scale: CGFloat(scale))
        }
        img = finish(img, a)
        if a.applyStyle, let style { img = style(img) }
        return img
    }

    /// Measures this RAW file's noise at full resolution (centre crop), as it looks right after
    /// decoding with these settings, i.e. where the denoiser works.
    static func measureNoise(url: URL, _ a: RAWAdjustments, context: CIContext) -> NoiseAnalysis? {
        var plain = a
        plain.denoise = 0
        guard let img = develop(url: url, plain, scale: 1, iso: nil, style: nil, decodeOnly: true) else { return nil }
        return NoiseAnalysis.analyze(img, context: context)
    }

    /// Tone and colour steps shared by RAW and JPEG editing.
    static func finish(_ input: CIImage, _ a: RAWAdjustments) -> CIImage {
        var img = input
        let hs = CIFilter.highlightShadowAdjust()
        hs.inputImage = img
        hs.highlightAmount = 1 + a.highlights
        hs.shadowAmount = a.shadows
        img = hs.outputImage ?? img

        // Whites and blacks move the ends of the tone curve, then the user's curve on top.
        let lo = CGFloat(-a.blacks * 0.12)
        let hi = CGFloat(1 + a.whites * 0.12)
        func y(_ v: Float) -> CGFloat { lo + CGFloat(v) * (hi - lo) }
        let curve = CIFilter.toneCurve()
        curve.inputImage = img
        curve.point0 = CGPoint(x: 0, y: y(a.curve[0]))
        curve.point1 = CGPoint(x: 0.25, y: y(a.curve[1]))
        curve.point2 = CGPoint(x: 0.5, y: y(a.curve[2]))
        curve.point3 = CGPoint(x: 0.75, y: y(a.curve[3]))
        curve.point4 = CGPoint(x: 1, y: y(a.curve[4]))
        img = curve.outputImage ?? img

        if a.clarity > 0 {
            // Local contrast: a wide, gentle unsharp mask.
            let usm = CIFilter.unsharpMask()
            usm.inputImage = img
            usm.radius = Float(max(input.extent.width, input.extent.height) / 60)
            usm.intensity = a.clarity * 0.6
            img = usm.outputImage?.cropped(to: input.extent) ?? img
        }

        let color = CIFilter.colorControls()
        color.inputImage = img
        color.saturation = a.profile == .monochrome ? 0 : a.saturation * a.profile.tone.saturation
        img = color.outputImage ?? img

        let vib = CIFilter.vibrance()
        vib.inputImage = img
        vib.amount = a.vibrance + a.profile.tone.vibrance
        img = vib.outputImage ?? img
        return img
    }

    /// One-tap starting point from the photo's brightness spread: exposure toward a mid-grey
    /// median, highlights pulled back when they clip, shadows lifted when they block up.
    static func autoTone(_ image: CIImage, base: RAWAdjustments, context: CIContext) -> RAWAdjustments {
        var a = base
        guard let stats = LumaStats.measure(image, context: context) else { return a }
        let median = max(stats.median, 0.01)
        let ev = log2(pow(0.45, 2.2) / pow(median, 2.2))
        a.exposure = max(-2.5, min(2.5, base.exposure + Float(ev)))
        a.highlights = stats.high > 0.97 ? -0.6 : -0.2
        a.shadows = stats.low < 0.04 ? 0.35 : 0.1
        a.whites = stats.high < 0.85 ? 0.3 : 0
        a.blacks = stats.low > 0.08 ? 0.3 : 0
        a.vibrance = max(a.vibrance, 0.15)
        a.contrast = max(a.contrast, 0.05)
        return a
    }

    static func jpegData(_ image: CIImage, context: CIContext, heif: Bool, quality: Double, maxPixel: Int?) -> Data? {
        var img = image
        if let maxPixel {
            let long = max(img.extent.width, img.extent.height)
            if long > CGFloat(maxPixel) {
                let s = CGFloat(maxPixel) / long
                let f = CIFilter.lanczosScaleTransform()
                f.inputImage = img
                f.scale = Float(s)
                f.aspectRatio = 1
                img = f.outputImage ?? img
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.displayP3) else { return nil }
        let opts = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality]
        return heif ? context.heifRepresentation(of: img, format: .RGBA8, colorSpace: space, options: opts)
                    : context.jpegRepresentation(of: img, colorSpace: space, options: opts)
    }
}

/// Brightness percentiles of a small rendering, 0...1 in display values.
struct LumaStats {
    var low: Double
    var median: Double
    var high: Double

    static func measure(_ image: CIImage, context: CIContext) -> LumaStats? {
        let long = max(image.extent.width, image.extent.height)
        guard long > 0 else { return nil }
        let small = image.transformed(by: CGAffineTransform(scaleX: 160 / long, y: 160 / long))
        guard let cg = context.createCGImage(small, from: small.extent),
              let hist = Histogram(cg) else { return nil }
        return LumaStats(low: hist.percentile(0.02), median: hist.percentile(0.5), high: hist.percentile(0.98))
    }
}

/// 256-bin histograms of red, green, blue and luminance.
struct Histogram {
    var red = [Int](repeating: 0, count: 256)
    var green = [Int](repeating: 0, count: 256)
    var blue = [Int](repeating: 0, count: 256)
    var luma = [Int](repeating: 0, count: 256)
    var total = 0

    init?(_ cg: CGImage) {
        let w = min(cg.width, 400), h = max(1, Int(Double(cg.height) * Double(w) / Double(max(cg.width, 1))))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        for i in 0..<(w * h) {
            let r = Int(px[i * 4]), g = Int(px[i * 4 + 1]), b = Int(px[i * 4 + 2])
            red[r] += 1; green[g] += 1; blue[b] += 1
            luma[min(255, (r * 54 + g * 183 + b * 19) >> 8)] += 1
        }
        total = w * h
    }

    func percentile(_ p: Double) -> Double {
        let target = Int(Double(total) * p)
        var sum = 0
        for (i, c) in luma.enumerated() {
            sum += c
            if sum >= target { return Double(i) / 255 }
        }
        return 1
    }

    /// Share of pixels at the very ends, for clipping warnings.
    var clippedShadows: Double { total == 0 ? 0 : Double(luma[0] + luma[1]) / Double(total) }
    var clippedHighlights: Double { total == 0 ? 0 : Double(luma[254] + luma[255]) / Double(total) }
}

// MARK: - Denoise

/// Starting values per ISO, from ISO 6400 up. Strength scales the non-local means filter
/// against the noise measured in the photo (0.5 = the standard setting for that noise level),
/// so a clean photo stays almost untouched whatever the slider says. Keep detail puts back part
/// of the removed brightness grain, as Lightroom's Detail slider does; colour noise mostly
/// matters from ISO 25600.
struct DenoisePreset: Equatable {
    var strength: Float
    var detail: Float
    var color: Float

    private static let table: [(iso: Double, p: DenoisePreset)] = [
        (3200, DenoisePreset(strength: 0.35, detail: 0.6, color: 0.25)),
        (6400, DenoisePreset(strength: 0.45, detail: 0.5, color: 0.3)),
        (12800, DenoisePreset(strength: 0.5, detail: 0.45, color: 0.4)),
        (25600, DenoisePreset(strength: 0.58, detail: 0.4, color: 0.55)),
        (51200, DenoisePreset(strength: 0.66, detail: 0.35, color: 0.65)),
        (102400, DenoisePreset(strength: 0.75, detail: 0.3, color: 0.75)),
    ]

    /// Interpolated on a log scale (each ISO stop is one step).
    static func forISO(_ iso: Int) -> DenoisePreset {
        let x = log2(Double(max(iso, 100)))
        let pts = table.map { (log2($0.iso), $0.p) }
        if x <= pts[0].0 { return pts[0].1 }
        if x >= pts[pts.count - 1].0 { return pts[pts.count - 1].1 }
        for i in 1..<pts.count where x <= pts[i].0 {
            let (x0, a) = pts[i - 1], (x1, b) = pts[i]
            let t = Float((x - x0) / (x1 - x0))
            return DenoisePreset(strength: a.strength + (b.strength - a.strength) * t,
                                 detail: a.detail + (b.detail - a.detail) * t,
                                 color: a.color + (b.color - a.color) * t)
        }
        return pts[pts.count - 1].1
    }

    // Last settings saved from the denoise screen, for "last used" in batch denoise.
    static let strengthKey = "denoiseLastStrength"
    static let detailKey = "denoiseLastDetail"
    static let colorKey = "denoiseLastColor"

    static var lastUsed: DenoisePreset? {
        let d = UserDefaults.standard
        guard d.object(forKey: strengthKey) != nil else { return nil }
        return DenoisePreset(strength: d.float(forKey: strengthKey), detail: d.float(forKey: detailKey), color: d.float(forKey: colorKey))
    }

    func remember() {
        let d = UserDefaults.standard
        d.set(strength, forKey: Self.strengthKey)
        d.set(detail, forKey: Self.detailKey)
        d.set(color, forKey: Self.colorKey)
    }
}

/// The photo's own noise, measured at two scales because camera JPEGs rarely have fine,
/// pixel-sized noise: in-camera processing and compression turn it into coarser grain.
/// - Fine: the larger of Immerkaer's estimate (a small Laplacian-like filter, robust median)
///   and the spread inside flat 8x8 blocks after removing their shading.
/// - Coarse: the same block measure on a half-size copy. Pure pixel noise halves there; grain
///   doesn't, which tells the denoiser to clean the coarse scale too.
/// Five 256 px areas are sampled (centre and quarters), clipped areas skipped, and a low
/// percentile of the block spreads used, because texture only makes blocks look noisier.
struct NoiseAnalysis: Equatable {
    /// Noise standard deviation in display (gamma) values 0...1, at full resolution.
    var sigma: Float
    /// Noise left in a half-size copy (pure pixel noise would give sigma / 2).
    var coarse: Float = 0

    var isClean: Bool { sigma < 0.0015 && coarse < 0.0012 }
    /// Grain much coarser than a pixel: worth a second pass at half size.
    var hasCoarseGrain: Bool { coarse > 0.0012 && coarse > 0.65 * sigma }

    /// A rough figure for when the photo can't be measured.
    static func estimate(iso: Int) -> Float { Float(0.0035 * sqrt(Double(max(iso, 100)) / 100)) }

    static func analyze(_ image: CIImage, context: CIContext) -> NoiseAnalysis? {
        let e = image.extent
        let side = floor(min(256, e.width / 3, e.height / 3) / 16) * 16
        guard side >= 64 else { return nil }
        let g = image.applyingFilter("CILinearToSRGBToneCurve")
        let spots: [(CGFloat, CGFloat)] = [(0.5, 0.5), (0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)]
        var immer: [Float] = []
        var fineBlocks: [Float] = []
        var coarseBlocks: [Float] = []
        let n = Int(side)
        for (fx, fy) in spots {
            let rect = CGRect(x: floor(e.minX + e.width * fx - side / 2), y: floor(e.minY + e.height * fy - side / 2),
                              width: side, height: side)
            guard let l = luma(g, context: context, rect: rect), l.count == n * n else { continue }
            if let v = immerkaer(l, width: n, height: n) { immer.append(v) }
            fineBlocks += blockSpreads(l, width: n, height: n)
            var half = [Float](repeating: 0, count: (n / 2) * (n / 2))
            for y in 0..<(n / 2) {
                for x in 0..<(n / 2) {
                    let i = 2 * y * n + 2 * x
                    half[y * (n / 2) + x] = (l[i] + l[i + 1] + l[i + n] + l[i + n + 1]) / 4
                }
            }
            coarseBlocks += blockSpreads(half, width: n / 2, height: n / 2)
        }
        guard !immer.isEmpty || !fineBlocks.isEmpty else { return nil }
        immer.sort()
        let im = immer.isEmpty ? 0 : (immer.count >= 3 ? immer[1] : immer[0])
        let fine = max(im, quartile(fineBlocks))
        return NoiseAnalysis(sigma: fine, coarse: quartile(coarseBlocks))
    }

    /// Lower quartile of block spreads, corrected so pure noise gives its true level.
    private static func quartile(_ v: [Float]) -> Float {
        guard v.count >= 8 else { return 0 }
        let s = v.sorted()
        return s[s.count / 4] / 0.94
    }

    private static func immerkaer(_ p: [Float], width w: Int, height h: Int) -> Float? {
        guard w > 2, h > 2, p.count >= w * h else { return nil }
        var clipped = 0
        for v in p where v < 0.02 || v > 0.98 { clipped += 1 }
        guard clipped * 3 < p.count else { return nil }
        var values: [Float] = []
        values.reserveCapacity((w - 2) * (h - 2))
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let c = 4 * p[i] - 2 * (p[i - 1] + p[i + 1] + p[i - w] + p[i + w])
                    + p[i - w - 1] + p[i - w + 1] + p[i + w - 1] + p[i + w + 1]
                values.append(abs(c))
            }
        }
        values.sort()
        return values[values.count / 2] / (0.6745 * 6)
    }

    /// Spread left in each 8x8 block after removing its average and its tilt (shading), for
    /// blocks with no clipped pixel. Blocks flattened completely by JPEG compression are skipped.
    private static func blockSpreads(_ p: [Float], width w: Int, height h: Int) -> [Float] {
        var out: [Float] = []
        let xs: [Float] = (0..<8).map { Float($0) - 3.5 }
        let sxx: Float = 8 * xs.reduce(0) { $0 + $1 * $1 }
        var by = 0
        while by + 8 <= h {
            var bx = 0
            while bx + 8 <= w {
                var sum: Float = 0, gx: Float = 0, gy: Float = 0
                var clipped = false
                for y in 0..<8 {
                    for x in 0..<8 {
                        let v = p[(by + y) * w + bx + x]
                        if v < 0.02 || v > 0.98 { clipped = true }
                        sum += v; gx += v * xs[x]; gy += v * xs[y]
                    }
                }
                if !clipped {
                    let mean = sum / 64, ax = gx / sxx, ay = gy / sxx
                    var r2: Float = 0
                    for y in 0..<8 {
                        for x in 0..<8 {
                            let d = p[(by + y) * w + bx + x] - mean - ax * xs[x] - ay * xs[y]
                            r2 += d * d
                        }
                    }
                    let sd = sqrt(r2 / 61)
                    if sd > 0.0008 { out.append(sd) }
                }
                bx += 8
            }
            by += 8
        }
        return out
    }

    /// Luminance of an image region as floats.
    static func luma(_ image: CIImage, context: CIContext, rect: CGRect) -> [Float]? {
        let w = Int(rect.width), h = Int(rect.height)
        guard w > 0, h > 0 else { return nil }
        var px = [Float](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { buf in
            context.render(image, toBitmap: buf.baseAddress!, rowBytes: w * 16, bounds: rect,
                           format: .RGBAf, colorSpace: nil)
        }
        var out = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            out[i] = 0.2126 * px[i * 4] + 0.7152 * px[i * 4 + 1] + 0.0722 * px[i * 4 + 2]
        }
        return out
    }
}

/// Noise reduction for high-ISO photos:
/// 1. Brightness noise: non-local means (patch-based, the classical family BM3D comes from).
///    It averages only pixels whose surroundings look alike, so texture and edges are kept and
///    nothing is invented. The filter strength is set from the measured noise.
/// 2. Coarse grain: when the photo's grain is coarser than a pixel (camera JPEGs), the same
///    filter runs on a half-size copy and replaces the coarse part of the picture.
///    Steps 1 and 2 make a first estimate; a BM3D-style second step then uses it as a guide
///    and averages the original pixels over a wider window.
/// 3. Colour noise: colour is averaged over a wide area across pixels of similar brightness.
/// 4. Keep detail: part of the removed brightness grain goes back in (up to 25%).
/// Works in display (gamma) values, which evens out noise between shadows and highlights.
enum ProDenoise {
    private static let library: Data? = Bundle.main.url(forResource: "default", withExtension: "metallib")
        .flatMap { try? Data(contentsOf: $0) }
    private static let nlmKernel: CIKernel? = library.flatMap { try? CIKernel(functionName: "nlmDenoise", fromMetalLibraryData: $0) }
    private static let chromaKernel: CIKernel? = library.flatMap { try? CIKernel(functionName: "chromaSmooth", fromMetalLibraryData: $0) }
    private static let mixKernel: CIColorKernel? = library.flatMap { try? CIColorKernel(functionName: "lumaMix", fromMetalLibraryData: $0) }
    private static let guidedKernel: CIKernel? = library.flatMap { try? CIKernel(functionName: "nlmGuided", fromMetalLibraryData: $0) }
    private static let replaceKernel: CIColorKernel? = library.flatMap { try? CIColorKernel(functionName: "bandReplace", fromMetalLibraryData: $0) }
    private static var reported = false

    private static func nlm(_ img: CIImage, extent: CGRect, sigma: Float, h: Float) -> CIImage {
        guard let kernel = nlmKernel else { return img }
        return kernel.apply(extent: extent, roiCallback: { _, r in r.insetBy(dx: -4, dy: -4) },
                            arguments: [img.clampedToExtent(), NSNumber(value: h * h), NSNumber(value: sigma * sigma)]) ?? img
    }

    /// Kept for callers that only know the ISO.
    static func suggestedStrength(iso: Int) -> Float { DenoisePreset.forISO(iso).strength }

    /// - Parameters:
    ///   - strength: 0...1; 0.5 is the standard setting for the measured noise.
    ///   - detail: 0...1; how much of the removed grain goes back (up to 25%).
    ///   - color: 0...1; how far colour noise is smoothed.
    ///   - analysis: this photo's measured noise; nil falls back to an ISO estimate.
    ///   - scale: < 1 for downscaled previews (they average pixels and show less noise).
    static func apply(_ input: CIImage, iso: Int, strength: Float, detail: Float, color: Float? = nil,
                      analysis: NoiseAnalysis? = nil, scale: CGFloat = 1) -> CIImage {
        guard strength > 0 else { return input }
        if !reported {
            reported = true
            DebugLog.note("Denoise kernels: library \(library != nil), nlm \(nlmKernel != nil), chroma \(chromaKernel != nil), mix \(mixKernel != nil), replace \(replaceKernel != nil), guided \(guidedKernel != nil)")
        }
        let extent = input.extent
        let s = Float(max(0.05, min(1, scale)))
        let measured = analysis ?? NoiseAnalysis(sigma: NoiseAnalysis.estimate(iso: iso), coarse: NoiseAnalysis.estimate(iso: iso) * 0.5)
        guard !measured.isClean else { return input }
        let sigma = max(measured.sigma, 0.0008) * s
        let colorAmount = color ?? DenoisePreset.forISO(iso).color
        let k = 0.6 + 1.2 * strength
        let k2 = 0.8 + 1.4 * strength

        let src = input.applyingFilter("CILinearToSRGBToneCurve")
        guard nlmKernel != nil else {
            let nr = CIFilter.noiseReduction()
            nr.inputImage = src
            nr.noiseLevel = sigma * 2 * strength
            nr.sharpness = 0.4 + detail
            return (nr.outputImage ?? src).applyingFilter("CISRGBToneCurveToLinear").cropped(to: extent)
        }

        // 1. First estimate at full size.
        var den = nlm(src, extent: extent, sigma: sigma, h: k * sigma)

        // 2. Coarse grain (typical of camera JPEGs): the same filter on a half-size copy, whose
        //    result replaces only the coarse part of the picture. Skipped for downscaled previews,
        //    which have already averaged it away.
        if measured.hasCoarseGrain, s > 0.6, let replace = replaceKernel {
            let sc = measured.coarse * 1.2
            let half = CGAffineTransform(scaleX: 0.5, y: 0.5)
            let lowExtent = extent.applying(half)
            let low = den.clampedToExtent()
                .applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": 0.5, "inputAspectRatio": 1])
                .cropped(to: lowExtent)
            let lowDen = nlm(low, extent: lowExtent, sigma: sc, h: k * sc)
            func up(_ i: CIImage) -> CIImage {
                i.clampedToExtent()
                    .applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": 2, "inputAspectRatio": 1])
                    .cropped(to: extent)
            }
            den = replace.apply(extent: extent, arguments: [den, up(low), up(lowDen)]) ?? den
        }

        // 3. Final step, BM3D-style: the first estimate guides the patch matching and the original
        //    pixels are averaged over a wider window. In tests on simulated ISO 6400 noise this
        //    left about a quarter of the noise in flat areas (roughly an ISO 400 level) with the
        //    texture as sharp as after the first step alone.
        if let guided = guidedKernel {
            let sg = 0.5 * sigma
            den = guided.apply(extent: extent, roiCallback: { _, r in r.insetBy(dx: -6, dy: -6) },
                               arguments: [src.clampedToExtent(), den.clampedToExtent(),
                                           NSNumber(value: (k2 * sg) * (k2 * sg)), NSNumber(value: sg * sg)]) ?? den
        }

        if colorAmount > 0, let chroma = chromaKernel {
            let radius = max(1, (2 + 10 * colorAmount) * s)
            let lumaSigma = 3 * max(sigma, measured.coarse * s) + 0.02
            let margin = CGFloat(radius) + 2
            den = chroma.apply(extent: extent, roiCallback: { _, r in r.insetBy(dx: -margin, dy: -margin) },
                               arguments: [den.clampedToExtent(), NSNumber(value: radius), NSNumber(value: lumaSigma * lumaSigma)]) ?? den
        }

        // Less grain goes back as the strength rises, so 100% is as clean as it gets.
        let keep = 0.25 * max(0, min(1, detail)) * (1 - 0.8 * strength)
        if keep > 0.001, let mix = mixKernel {
            den = mix.apply(extent: extent, arguments: [den, src, NSNumber(value: keep)]) ?? den
        }
        return den.applyingFilter("CISRGBToneCurveToLinear").cropped(to: extent)
    }
}

// MARK: - Photo details

/// Shooting details read from a file's EXIF and TIFF headers, laid out for the info panel.
struct PhotoMeta {
    /// ISO from EXIF. CR3 files often leave ISOSpeedRatings out and give it as
    /// RecommendedExposureIndex or ISOSpeed instead (EXIF 2.3 sensitivity types).
    static func isoValue(_ exif: [CFString: Any]) -> Int? {
        if let v = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue, v > 0 { return v }
        for key in [kCGImagePropertyExifRecommendedExposureIndex, kCGImagePropertyExifISOSpeed, kCGImagePropertyExifStandardOutputSensitivity] {
            if let v = (exif[key] as? NSNumber)?.intValue, v > 0 { return v }
        }
        return nil
    }

    struct Row: Identifiable { let id = UUID(); let label: String; let value: String }
    struct Group: Identifiable { let id = UUID(); let title: String; let rows: [Row] }

    var groups: [Group] = []
    var iso: Int?
    var headline: String = ""
    var summary: String = ""

    init(source: CGImageSource?, fileName: String, fileSize: Int64?, fallbackDate: Date?) {
        let props = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let aux = props[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]

        func str(_ v: Any?) -> String? {
            guard let v else { return nil }
            let s = "\(v)".trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : s
        }
        let make = str(tiff[kCGImagePropertyTIFFMake])
        var model = str(tiff[kCGImagePropertyTIFFModel])
        if let m = model, let mk = make, !m.lowercased().hasPrefix(mk.lowercased().components(separatedBy: " ").first ?? "") {
            model = "\(mk) \(m)"
        }
        let lens = str(exif[kCGImagePropertyExifLensModel]) ?? str(aux[kCGImagePropertyExifAuxLensModel])
        let focal = (exif[kCGImagePropertyExifFocalLength] as? Double).map { "\(Self.trim($0)) mm" }
        let focal35 = (exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Int).map { "\($0) mm" }
        let fnum = (exif[kCGImagePropertyExifFNumber] as? Double).map { "f/\(Self.trim($0))" }
        let shutter = (exif[kCGImagePropertyExifExposureTime] as? Double).map(Self.shutter)
        iso = PhotoMeta.isoValue(exif)
        let bias = (exif[kCGImagePropertyExifExposureBiasValue] as? Double).map { v -> String in
            v == 0 ? "0 EV" : String(format: "%+.1f EV", v)
        }
        let program = (exif[kCGImagePropertyExifExposureProgram] as? Int).flatMap(Self.program)
        let metering = (exif[kCGImagePropertyExifMeteringMode] as? Int).flatMap(Self.metering)
        let flash = (exif[kCGImagePropertyExifFlash] as? Int).map { $0 & 1 == 1 ? tr("Có đánh đèn") : tr("Không đánh đèn") }
        let wb = (exif[kCGImagePropertyExifWhiteBalance] as? Int).map { $0 == 0 ? tr("Tự động") : tr("Thủ công") }
        let dateText = str(exif[kCGImagePropertyExifDateTimeOriginal])
        let w = props[kCGImagePropertyPixelWidth] as? Int
        let h = props[kCGImagePropertyPixelHeight] as? Int
        let profile = str(props[kCGImagePropertyProfileName])
        let depth = props[kCGImagePropertyDepth] as? Int
        let type = source.flatMap { CGImageSourceGetType($0) as String? }

        headline = [model, lens].compactMap { $0 }.joined(separator: " · ")
        summary = [iso.map { "ISO \($0)" }, shutter, fnum, focal, bias].compactMap { $0 }.joined(separator: "   ")

        func rows(_ pairs: [(String, String?)]) -> [Row] { pairs.compactMap { p in p.1.map { Row(label: p.0, value: $0) } } }
        let camera = rows([(tr("Máy ảnh"), model), (tr("Ống kính"), lens), (tr("Tiêu cự"), focal),
                           (tr("Tiêu cự quy đổi 35mm"), focal35)])
        let exposure = rows([(tr("Tốc độ"), shutter), (tr("Khẩu độ"), fnum), ("ISO", iso.map(String.init)),
                             (tr("Bù sáng"), bias), (tr("Chế độ chụp"), program), (tr("Đo sáng"), metering),
                             (tr("Cân bằng trắng"), wb), (tr("Đèn"), flash)])
        var imageRows: [(String, String?)] = []
        if let w, let h {
            imageRows.append((tr("Kích thước"), "\(w) × \(h)"))
            imageRows.append((tr("Độ phân giải"), String(format: "%.1f MP", Double(w * h) / 1_000_000)))
        }
        imageRows.append((tr("Hồ sơ màu"), profile))
        imageRows.append((tr("Độ sâu màu"), depth.map { "\($0) bit" }))
        imageRows.append((tr("Định dạng"), type.map(Self.typeName)))
        let image = rows(imageRows)
        let date = dateText.flatMap(Self.parse) ?? fallbackDate
        let file = rows([(tr("Tên tệp"), fileName),
                         (tr("Dung lượng"), fileSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }),
                         (tr("Ngày chụp"), date.map { Self.dateFormatter.string(from: $0) })])
        groups = [Group(title: tr("Máy ảnh"), rows: camera), Group(title: tr("Phơi sáng"), rows: exposure),
                  Group(title: tr("Ảnh"), rows: image), Group(title: tr("Tệp"), rows: file)].filter { !$0.rows.isEmpty }
    }

    static func read(url: URL, fallbackDate: Date? = nil) -> PhotoMeta {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        return PhotoMeta(source: CGImageSourceCreateWithURL(url as CFURL, nil), fileName: url.lastPathComponent,
                         fileSize: size, fallbackDate: fallbackDate)
    }

    static func read(data: Data, name: String, size: Int64?, fallbackDate: Date?) -> PhotoMeta {
        PhotoMeta(source: CGImageSourceCreateWithData(data as CFData, nil), fileName: name, fileSize: size, fallbackDate: fallbackDate)
    }

    /// The Lightroom-style info line: ISO, shutter, aperture, focal length, compensation.
    static func summaryLine(url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let line = PhotoMeta(source: src, fileName: url.lastPathComponent, fileSize: nil, fallbackDate: nil).summary
        return line.isEmpty ? nil : line
    }

    static func iso(of url: URL) -> Int? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return nil }
        return PhotoMeta.isoValue(exif)
    }

    private static func trim(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    private static func shutter(_ t: Double) -> String {
        if t >= 1 { return "\(trim(t)) s" }
        return "1/\(Int((1 / t).rounded())) s"
    }

    private static func program(_ v: Int) -> String? {
        switch v {
        case 1: return tr("Thủ công (M)")
        case 2: return tr("Tự động theo chương trình (P)")
        case 3: return tr("Ưu tiên khẩu (Av)")
        case 4: return tr("Ưu tiên tốc độ (Tv)")
        case 7: return tr("Chân dung")
        case 8: return tr("Phong cảnh")
        default: return nil
        }
    }

    private static func metering(_ v: Int) -> String? {
        switch v {
        case 1: return tr("Trung bình")
        case 2: return tr("Trung tâm")
        case 3: return tr("Điểm")
        case 4: return tr("Nhiều điểm")
        case 5: return tr("Đánh giá")
        case 6: return tr("Một phần")
        default: return nil
        }
    }

    private static func typeName(_ uti: String) -> String {
        let u = uti.lowercased()
        if u.contains("cr3") || u.contains("raw") { return "RAW (CR3)" }
        if u.contains("jpeg") { return "JPEG" }
        if u.contains("heic") || u.contains("heif") { return "HEIF" }
        return uti
    }

    private static func parse(_ text: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: text)
    }

    static var dateFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }
}
