import Foundation
import CoreGraphics
import ImageIO
import EOSCore

/// Draws an original sample scene (sky, sun, hills, water, a face-like skin patch, a red jacket,
/// foliage and a gray ramp) so every look can be judged on the same picture. The scene is
/// generated in code: no third-party photo is used.
enum SampleScene {
    static func make(width: Int = 360, height: Int = 240) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, 1])! }

        // Sky: deep blue at the top to warm haze at the horizon (CG origin is bottom-left).
        let sky = CGGradient(colorsSpace: space, colors: [rgb(0.98, 0.78, 0.55), rgb(0.55, 0.72, 0.92), rgb(0.16, 0.36, 0.72)] as CFArray,
                             locations: [0, 0.45, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: h * 0.45), end: CGPoint(x: 0, y: h), options: [])

        // Sun with a soft glow.
        let sun = CGPoint(x: w * 0.78, y: h * 0.72)
        let glow = CGGradient(colorsSpace: space, colors: [rgb(1, 0.96, 0.8), rgb(1, 0.85, 0.55).copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: sun, startRadius: 0, endCenter: sun, endRadius: h * 0.22, options: [])
        ctx.setFillColor(rgb(1, 0.98, 0.9))
        ctx.fillEllipse(in: CGRect(x: sun.x - h * 0.05, y: sun.y - h * 0.05, width: h * 0.1, height: h * 0.1))

        // Distant mountains (cool) then near hills (green).
        func ridge(_ base: CGFloat, _ amp: CGFloat, _ freq: CGFloat, _ phase: CGFloat, _ color: CGColor) {
            ctx.beginPath()
            ctx.move(to: CGPoint(x: 0, y: 0))
            for x in stride(from: 0, through: w, by: 4) {
                let y = base + amp * sin(x / w * .pi * freq + phase) + amp * 0.4 * sin(x / w * .pi * freq * 3.1 + phase * 2)
                ctx.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.addLine(to: CGPoint(x: w, y: 0))
            ctx.closePath()
            ctx.setFillColor(color)
            ctx.fillPath()
        }
        ridge(h * 0.52, h * 0.06, 3, 0.4, rgb(0.42, 0.5, 0.66))
        ridge(h * 0.42, h * 0.05, 2, 1.7, rgb(0.24, 0.48, 0.26))

        // Water at the bottom with a lighter reflection band.
        let water = CGGradient(colorsSpace: space, colors: [rgb(0.08, 0.26, 0.36), rgb(0.3, 0.55, 0.68)] as CFArray, locations: [0, 1])!
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: w, height: h * 0.25))
        ctx.drawLinearGradient(water, start: .zero, end: CGPoint(x: 0, y: h * 0.25), options: [])
        ctx.restoreGState()
        ctx.setFillColor(rgb(0.95, 0.85, 0.65).copy(alpha: 0.5)!)
        ctx.fill(CGRect(x: w * 0.7, y: h * 0.1, width: w * 0.16, height: h * 0.03))

        // Foliage clumps.
        for (i, c) in [rgb(0.18, 0.42, 0.16), rgb(0.35, 0.58, 0.2), rgb(0.55, 0.66, 0.24)].enumerated() {
            ctx.setFillColor(c)
            ctx.fillEllipse(in: CGRect(x: w * (0.02 + CGFloat(i) * 0.07), y: h * 0.2, width: w * 0.12, height: h * 0.2))
        }

        // A person: red jacket and a skin-tone face.
        ctx.setFillColor(rgb(0.78, 0.12, 0.14))
        ctx.fill(CGRect(x: w * 0.36, y: h * 0.12, width: w * 0.14, height: h * 0.24))
        ctx.setFillColor(rgb(0.88, 0.68, 0.55))
        ctx.fillEllipse(in: CGRect(x: w * 0.385, y: h * 0.36, width: w * 0.09, height: h * 0.16))
        ctx.setFillColor(rgb(0.15, 0.1, 0.08))
        ctx.fill(CGRect(x: w * 0.385, y: h * 0.47, width: w * 0.09, height: h * 0.05))

        // Gray ramp strip along the bottom edge for judging contrast and tint.
        let steps = 10
        for i in 0..<steps {
            let v = CGFloat(i) / CGFloat(steps - 1)
            ctx.setFillColor(rgb(v, v, v))
            ctx.fill(CGRect(x: w * CGFloat(i) / CGFloat(steps), y: 0, width: w / CGFloat(steps) + 1, height: h * 0.05))
        }
        return ctx.makeImage()
    }
}

/// Sample photos the user picked from their library for judging looks. Stored inside the app
/// (Documents/StyleSamples) as resized JPEGs, so no third-party photo ships with the app.
@MainActor
final class SampleStore: ObservableObject {
    struct Sample: Identifiable, Equatable {
        let id: String
        let url: URL?          // nil for the generated scene
        var isGenerated: Bool { url == nil }
    }

    static let generatedID = "scene"
    @Published private(set) var samples: [Sample] = []
    @Published var activeID: String {
        didSet { UserDefaults.standard.set(activeID, forKey: "style.sampleID") }
    }

    private let folder: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("StyleSamples", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    init() {
        activeID = UserDefaults.standard.string(forKey: "style.sampleID") ?? SampleStore.generatedID
        reload()
        if !samples.contains(where: { $0.id == activeID }) { activeID = SampleStore.generatedID }
    }

    var active: Sample { samples.first { $0.id == activeID } ?? Sample(id: Self.generatedID, url: nil) }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let sorted = files.filter { $0.pathExtension.lowercased() == "jpg" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        samples = [Sample(id: Self.generatedID, url: nil)] + sorted.map { Sample(id: $0.lastPathComponent, url: $0) }
    }

    /// Saves a picked photo (any format ImageIO reads), resized to 1600 px on the long side.
    func add(imageData: Data) -> Bool {
        guard let src = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
              ] as CFDictionary) else { return false }
        let name = "sample-\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
        let url = folder.appendingPathComponent(name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return false }
        reload()
        activeID = name
        return true
    }

    func remove(_ sample: Sample) {
        guard let url = sample.url else { return }
        try? FileManager.default.removeItem(at: url)
        if activeID == sample.id { activeID = Self.generatedID }
        reload()
    }

    /// Small version of an image file for the style tiles.
    nonisolated static func loadImage(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary)
    }
}

/// Renders a small sample thumbnail per look, off the main thread, and caches it.
/// The base picture is the active sample (a photo the user picked, or the generated scene).
@MainActor
final class StyleThumbnails: ObservableObject {
    @Published private(set) var images: [String: CGImage] = [:]
    private var inFlight: Set<String> = []
    private let queue = DispatchQueue(label: "style.thumbs", qos: .userInitiated, attributes: .concurrent)
    private var base: (pixels: [UInt8], width: Int, height: Int)?
    private var baseKey = ""
    private var generation = 0

    init() {
        setBase(url: nil, key: SampleStore.generatedID)
    }

    /// Switches the picture every tile is rendered on. Clears the cache when it changes.
    func setBase(url: URL?, key: String) {
        guard key != baseKey else { return }
        baseKey = key
        generation += 1
        images = [:]
        inFlight = []
        let image = url.flatMap { SampleStore.loadImage($0, maxPixel: 240) } ?? SampleScene.make(width: 180, height: 120)
        base = StyleThumbnails.pixels(of: image)
    }

    func request(_ look: LookRecipe) {
        guard images[look.id] == nil, !inFlight.contains(look.id), let base else { return }
        inFlight.insert(look.id)
        let gen = generation
        queue.async { [weak self] in
            let image = StyleThumbnails.render(look, base: base)
            Task { @MainActor in
                guard let self, self.generation == gen else { return }
                self.inFlight.remove(look.id)
                if let image { self.images[look.id] = image }
            }
        }
    }
    nonisolated static func pixels(of image: CGImage?) -> (pixels: [UInt8], width: Int, height: Int)? {
        guard let image else { return nil }
        let w = image.width, h = image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ok = buf.withUnsafeMutableBytes { ptr -> Bool in
            guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (buf, w, h) : nil
    }

    nonisolated static func render(_ look: LookRecipe, base: (pixels: [UInt8], width: Int, height: Int)) -> CGImage? {
        var out = base.pixels
        let count = base.width * base.height
        for i in 0..<count {
            let o = i * 4
            let r = Double(out[o]) / 255, g = Double(out[o + 1]) / 255, b = Double(out[o + 2]) / 255
            let (nr, ng, nb) = LUTBuilder.apply(look, (r, g, b))
            out[o] = UInt8(max(0, min(255, (nr * 255).rounded())))
            out[o + 1] = UInt8(max(0, min(255, (ng * 255).rounded())))
            out[o + 2] = UInt8(max(0, min(255, (nb * 255).rounded())))
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let provider = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: base.width, height: base.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: base.width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
