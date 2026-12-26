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

/// Starting values per ISO, from ISO 6400 up. Based on common Lightroom practice for high-ISO
/// files (luminance NR around 30 to 50 at ISO 6400, about 50 at 12800, 60 to 80 beyond, with
/// Detail kept at 50 to 80 so fine texture survives; colour noise mostly matters from ISO 25600).
/// Strength 0.5 means "remove exactly the measured noise"; lower keeps more grain.
struct DenoisePreset: Equatable {
    var strength: Float
    var detail: Float
    var color: Float

    private static let table: [(iso: Double, p: DenoisePreset)] = [
        (3200, DenoisePreset(strength: 0.0, detail: 0.75, color: 0.2)),
        (6400, DenoisePreset(strength: 0.4, detail: 0.72, color: 0.3)),
        (12800, DenoisePreset(strength: 0.5, detail: 0.64, color: 0.42)),
        (25600, DenoisePreset(strength: 0.6, detail: 0.56, color: 0.55)),
        (51200, DenoisePreset(strength: 0.72, detail: 0.5, color: 0.66)),
        (102400, DenoisePreset(strength: 0.82, detail: 0.45, color: 0.75)),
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
}

/// Noise measured on a 100% crop of the photo itself, so the denoiser removes this photo's
/// actual noise instead of a guess from its ISO.
/// - Noise level: median absolute value of the finest detail band divided by 0.6745 (the
///   standard robust estimate for Gaussian noise; edges barely move a median).
/// - Per band, a BayesShrink threshold: noise variance / signal spread. Bands full of real
///   detail get a small threshold (detail kept), flat noisy bands a large one.
struct NoiseAnalysis: Equatable {
    /// Noise in the finest band, display values 0...1, at full resolution.
    var sigma: Float
    /// Soft thresholds for the four bands, finest first, at full resolution.
    var thresholds: [Float]

    static func analyze(_ image: CIImage, context: CIContext) -> NoiseAnalysis? {
        let side: CGFloat = min(512, image.extent.width, image.extent.height)
        guard side >= 64 else { return nil }
        let rect = CGRect(x: image.extent.midX - side / 2, y: image.extent.midY - side / 2, width: side, height: side).integral
        let crop = image.cropped(to: rect).applyingFilter("CILinearToSRGBToneCurve")
        let bands = ProDenoise.bands(of: crop, scale: 1)
        guard let fine = luma(bands[0], context: context, rect: rect) else { return nil }
        var absFine = fine.map { abs($0) }
        let sigma1 = median(&absFine) / 0.6745
        guard sigma1 > 0.0002 else { return NoiseAnalysis(sigma: sigma1, thresholds: [0, 0, 0, 0]) }
        let ratios = ProDenoise.noiseRatios(context: context)
        var thresholds: [Float] = []
        for (k, band) in bands.enumerated() {
            let values = k == 0 ? fine : (luma(band, context: context, rect: rect) ?? [])
            guard !values.isEmpty else { thresholds.append(0); continue }
            let sigmaK = sigma1 * ratios[k] / ratios[0]
            let variance = values.reduce(0) { $0 + $1 * $1 } / Float(values.count)
            let signal = sqrt(max(variance - sigmaK * sigmaK, 1e-10))
            thresholds.append(min(4 * sigmaK, sigmaK * sigmaK / signal))
        }
        return NoiseAnalysis(sigma: sigma1, thresholds: thresholds)
    }

    /// Luminance of a band image as floats (bands keep negative values).
    static func luma(_ image: CIImage, context: CIContext, rect: CGRect) -> [Float]? {
        let w = Int(rect.width), h = Int(rect.height)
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

    private static func median(_ v: inout [Float]) -> Float {
        guard !v.isEmpty else { return 0 }
        v.sort()
        return v[v.count / 2]
    }
}

/// Noise reduction for high-ISO photos, built from Core Image steps:
/// 1. Colour noise: the colour part of the picture is smoothed while its brightness stays sharp.
/// 2. Brightness noise: the picture is split into four detail bands (fine to coarse, like a
///    wavelet transform). In each band, swings smaller than the band's threshold are treated as
///    noise and shrunk toward zero (soft thresholding); larger swings (edges, texture) are kept.
///    Thresholds come from `NoiseAnalysis` when the photo was measured, else from the ISO.
/// Works in display (gamma) values so shadows, where noise shows most, get their share.
enum ProDenoise {
    private static let luma = "vec3(0.2126, 0.7152, 0.0722)"
    static let radii: [CGFloat] = [1, 2, 4, 8]

    private static let chromaKernel = CIColorKernel(source: """
    kernel vec4 chromaMerge(__sample a, __sample b) {
        float la = dot(a.rgb, \(luma));
        float lb = dot(b.rgb, \(luma));
        return vec4(b.rgb - vec3(lb) + vec3(la), a.a);
    }
    """)

    private static let bandKernel = CIColorKernel(source: """
    kernel vec4 bandShrink(__sample fine, __sample coarse, __sample acc, float t) {
        vec3 d = fine.rgb - coarse.rgb;
        float l = abs(dot(d, \(luma)));
        float k = l > 0.000001 ? max(l - t, 0.0) / l : 0.0;
        return vec4(acc.rgb + d * k, 1.0);
    }
    """)

    private static let differenceKernel = CIColorKernel(source: """
    kernel vec4 bandDiff(__sample fine, __sample coarse) {
        return vec4(fine.rgb - coarse.rgb, 1.0);
    }
    """)

    /// Kept for callers that only know the ISO.
    static func suggestedStrength(iso: Int) -> Float { DenoisePreset.forISO(iso).strength }

    static func blur(_ i: CIImage, _ r: CGFloat, scale s: CGFloat, extent: CGRect) -> CIImage {
        i.clampedToExtent().applyingGaussianBlur(sigma: Double(max(0.5, r * s))).cropped(to: extent)
    }

    /// The four detail bands (finest first), as used by the denoiser.
    static func bands(of image: CIImage, scale: CGFloat) -> [CIImage] {
        let extent = image.extent
        var levels = [image]
        for r in radii { levels.append(blur(image, r, scale: scale, extent: extent)) }
        return (0..<radii.count).map { k in
            differenceKernel?.apply(extent: extent, arguments: [levels[k], levels[k + 1]]) ?? image
        }
    }

    private static var cachedRatios: [Float]?

    /// How much of pure white noise each band keeps, measured once on random noise. Lets the
    /// noise measured in the finest band be carried over to the coarser ones.
    static func noiseRatios(context: CIContext) -> [Float] {
        if let cachedRatios { return cachedRatios }
        let rect = CGRect(x: 0, y: 0, width: 256, height: 256)
        let noise = CIFilter.randomGenerator().outputImage?.cropped(to: rect)
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                          "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        var ratios: [Float] = [0.6, 0.3, 0.15, 0.075]
        if let noise, let base = NoiseAnalysis.luma(noise, context: context, rect: rect) {
            let mean = base.reduce(0, +) / Float(base.count)
            let std0 = sqrt(base.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(base.count))
            let measured = bands(of: noise, scale: 1).compactMap { NoiseAnalysis.luma($0, context: context, rect: rect) }
            if measured.count == 4, std0 > 0 {
                ratios = measured.map { b in sqrt(b.reduce(0) { $0 + $1 * $1 } / Float(b.count)) / std0 }
            }
        }
        cachedRatios = ratios
        return ratios
    }

    /// - Parameters:
    ///   - strength: 0...1; 0.5 removes the measured noise, more smooths further.
    ///   - detail: 0...1; protects the finest band (texture, eyelashes).
    ///   - color: 0...1; how far colour noise is smoothed.
    ///   - analysis: this photo's measured noise; nil falls back to an ISO estimate.
    ///   - scale: < 1 for downscaled previews (they average pixels and show less noise).
    static func apply(_ input: CIImage, iso: Int, strength: Float, detail: Float, color: Float? = nil,
                      analysis: NoiseAnalysis? = nil, scale: CGFloat = 1) -> CIImage {
        guard strength > 0 else { return input }
        let extent = input.extent
        let s = CGFloat(max(0.05, min(1, scale)))
        let colorAmount = color ?? DenoisePreset.forISO(iso).color
        let gain = 0.3 + 1.4 * strength

        // Thresholds at full resolution, then scaled to this rendering.
        var t: [Float]
        if let analysis, analysis.thresholds.count == 4 {
            t = analysis.thresholds
        } else {
            let sigma = Float(0.0035 * sqrt(Double(max(iso, 100)) / 100))
            t = [sigma, sigma * 0.7, sigma * 0.45, sigma * 0.3]
        }
        t = t.enumerated().map { k, v in v * gain * Float(s) * (k == 0 ? (1 - 0.6 * detail) : 1) }

        var img = input.applyingFilter("CILinearToSRGBToneCurve")

        guard let chroma = chromaKernel, let band = bandKernel else {
            let nr = CIFilter.noiseReduction()
            nr.inputImage = img
            nr.noiseLevel = t[0] * 2
            nr.sharpness = 0.4 + detail
            return (nr.outputImage ?? img).applyingFilter("CISRGBToneCurveToLinear").cropped(to: extent)
        }

        // 1. Colour noise.
        if colorAmount > 0 {
            let cr = 1.5 + 8 * CGFloat(colorAmount)
            if let merged = chroma.apply(extent: extent, arguments: [img, blur(img, cr, scale: s, extent: extent)]) { img = merged }
        }

        // 2. Brightness noise, four bands.
        var levels = [img]
        for r in radii { levels.append(blur(img, r, scale: s, extent: extent)) }
        var acc = levels[radii.count]
        for k in stride(from: radii.count, through: 1, by: -1) {
            if let next = band.apply(extent: extent, arguments: [levels[k - 1], levels[k], acc, t[k - 1]]) { acc = next }
        }
        var out = acc
        if detail > 0.4 {
            let sharpen = CIFilter.sharpenLuminance()
            sharpen.inputImage = out
            sharpen.sharpness = (detail - 0.4) * 0.6
            out = sharpen.outputImage ?? out
        }
        return out.applyingFilter("CISRGBToneCurveToLinear").cropped(to: extent)
    }
}

// MARK: - Photo details

/// Shooting details read from a file's EXIF and TIFF headers, laid out for the info panel.
struct PhotoMeta {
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
        iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first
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
        return (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first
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
