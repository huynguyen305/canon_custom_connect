import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit

/// Non-destructive RAW development with Core Image's RAW engine (CIRAWFilter, iOS 15+).
/// Apple lists the Canon EOS RP among supported RAW cameras.
struct RAWAdjustments: Equatable {
    var exposure: Float = 0          // EV
    var temperature: Float = 5500    // K
    var tint: Float = 0
    var contrast: Float = 0          // -1...1
    var highlights: Float = 0        // -1...0 recovers
    var shadows: Float = 0           // 0...1 lifts
    var saturation: Float = 1
    var vibrance: Float = 0
    var sharpness: Float = 0.5
    var luminanceNR: Float = 0.2
    var colorNR: Float = 0.2
    /// Five-point tone curve, y values for x = 0, 0.25, 0.5, 0.75, 1.
    var curve: [Float] = [0, 0.25, 0.5, 0.75, 1]
}

@MainActor
final class RAWEditor: ObservableObject {
    let url: URL
    @Published var adjustments = RAWAdjustments()
    @Published private(set) var preview: UIImage?
    @Published private(set) var isRendering = false

    private let context = CIContext(options: [.cacheIntermediates: false])
    private var renderTask: Task<Void, Never>?
    private let looks: LookStore

    init(url: URL, looks: LookStore) {
        self.url = url
        self.looks = looks
        if let raw = CIRAWFilter(imageURL: url) {
            adjustments.temperature = raw.neutralTemperature
            adjustments.tint = raw.neutralTint
        }
    }

    func renderPreview() {
        renderTask?.cancel()
        let adj = adjustments
        renderTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000) // debounce slider drags
            guard let self, !Task.isCancelled else { return }
            self.isRendering = true
            let image = self.develop(adj, scale: 0.25)
            if let image, let cg = self.context.createCGImage(image, from: image.extent) {
                self.preview = UIImage(cgImage: cg)
            }
            self.isRendering = false
        }
    }

    func develop(_ a: RAWAdjustments, scale: Float) -> CIImage? {
        guard let raw = CIRAWFilter(imageURL: url) else { return nil }
        raw.scaleFactor = scale
        raw.exposure = a.exposure
        raw.neutralTemperature = a.temperature
        raw.neutralTint = a.tint
        raw.sharpnessAmount = a.sharpness
        raw.luminanceNoiseReductionAmount = a.luminanceNR
        raw.colorNoiseReductionAmount = a.colorNR
        raw.contrastAmount = a.contrast
        guard var img = raw.outputImage else { return nil }

        let hs = CIFilter.highlightShadowAdjust()
        hs.inputImage = img
        hs.highlightAmount = 1 + a.highlights
        hs.shadowAmount = a.shadows
        img = hs.outputImage ?? img

        let curve = CIFilter.toneCurve()
        curve.inputImage = img
        curve.point0 = CGPoint(x: 0, y: CGFloat(a.curve[0]))
        curve.point1 = CGPoint(x: 0.25, y: CGFloat(a.curve[1]))
        curve.point2 = CGPoint(x: 0.5, y: CGFloat(a.curve[2]))
        curve.point3 = CGPoint(x: 0.75, y: CGFloat(a.curve[3]))
        curve.point4 = CGPoint(x: 1, y: CGFloat(a.curve[4]))
        img = curve.outputImage ?? img

        let color = CIFilter.colorControls()
        color.inputImage = img
        color.saturation = a.saturation
        img = color.outputImage ?? img

        let vib = CIFilter.vibrance()
        vib.inputImage = img
        vib.amount = a.vibrance
        img = vib.outputImage ?? img

        return looks.apply(img)
    }

    /// Full-resolution JPEG export to the app library and Photos.
    func export() async throws -> URL {
        guard let image = develop(adjustments, scale: 1),
              let space = CGColorSpace(name: CGColorSpace.displayP3),
              let data = context.jpegRepresentation(of: image, colorSpace: space,
                  options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95])
        else { throw CocoaError(.fileWriteUnknown) }
        let name = url.deletingPathExtension().lastPathComponent + "_edit.jpg"
        let out = CaptureCoordinator.folder.appendingPathComponent(name)
        try data.write(to: out, options: .atomic)
        try await PhotoSaver.savePhoto(data: data, uti: PhotoSaver.uti(forFileName: name))
        return out
    }
}
