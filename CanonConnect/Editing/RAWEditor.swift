import Foundation
import CoreImage
import UIKit

/// Non-destructive RAW development for one file: live preview, auto tone, copy and paste
/// of settings, export to Photos. The steps themselves are in `RAWDeveloper`.
@MainActor
final class RAWEditor: ObservableObject {
    let url: URL
    @Published var adjustments = RAWAdjustments()
    @Published private(set) var preview: UIImage?
    @Published private(set) var original: UIImage?
    @Published private(set) var histogram: Histogram?
    @Published private(set) var isRendering = false
    /// This file's measured noise (full-resolution centre crop); drives the denoiser.
    @Published private(set) var noise: NoiseAnalysis?
    let iso: Int?
    let asShotTemperature: Float
    let asShotTint: Float

    private let context = CIContext(options: [.cacheIntermediates: false])
    private var renderTask: Task<Void, Never>?
    private let looks: LookStore

    init(url: URL, looks: LookStore) {
        self.url = url
        self.looks = looks
        iso = PhotoMeta.iso(of: url)
        let raw = CIRAWFilter(imageURL: url)
        asShotTemperature = raw?.neutralTemperature ?? 5500
        asShotTint = raw?.neutralTint ?? 0
        adjustments.temperature = asShotTemperature
        adjustments.tint = asShotTint
        // From ISO 6400 up, files open with the denoiser on, set for this ISO, and Core Image's
        // own noise reduction turned down so the two don't smear detail twice.
        if let iso, iso >= 6400 {
            let p = DenoisePreset.forISO(iso)
            adjustments.denoise = p.strength
            adjustments.denoiseDetail = p.detail
            adjustments.denoiseColor = p.color
            adjustments.luminanceNR = 0
            adjustments.colorNR = 0.1
        }
        measureNoise()
    }

    /// Measures the file's real noise in the background, then re-renders with it.
    private func measureNoise() {
        let url = url, adj = adjustments
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                RAWDeveloper.measureNoise(url: url, adj, context: CIContext(options: [.cacheIntermediates: false]))
            }.value
            guard let self else { return }
            self.noise = result
            if let r = result { DebugLog.note("Noise \(url.lastPathComponent): sigma \(r.sigma), thresholds \(r.thresholds)") }
            self.renderPreview()
        }
    }

    /// Applies the starting values for this file's ISO (the Auto button of the denoise section).
    func suggestDenoise() {
        let p = DenoisePreset.forISO(iso ?? 6400)
        adjustments.denoise = max(p.strength, 0.3)
        adjustments.denoiseDetail = p.detail
        adjustments.denoiseColor = p.color
    }

    private var style: (CIImage) -> CIImage { { [looks] in looks.apply($0) } }

    func renderPreview() {
        renderTask?.cancel()
        let adj = adjustments
        renderTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000) // debounce slider drags
            guard let self, !Task.isCancelled else { return }
            self.isRendering = true
            if let image = RAWDeveloper.develop(url: self.url, adj, scale: 0.25, iso: self.iso, style: self.style, noise: self.noise),
               let cg = self.context.createCGImage(image, from: image.extent) {
                self.preview = UIImage(cgImage: cg)
                self.histogram = Histogram(cg)
            }
            if self.original == nil, let plain = RAWDeveloper.develop(url: self.url, RAWAdjustments(), scale: 0.25, iso: nil, style: nil),
               let cg = self.context.createCGImage(plain, from: plain.extent) {
                self.original = UIImage(cgImage: cg)
            }
            self.isRendering = false
        }
    }

    func autoTone() {
        guard let base = RAWDeveloper.develop(url: url, adjustments, scale: 0.15, iso: iso, style: nil) else { return }
        adjustments = RAWDeveloper.autoTone(base, base: adjustments, context: context)
    }

    func reset() {
        var a = RAWAdjustments()
        a.temperature = asShotTemperature
        a.tint = asShotTint
        adjustments = a
    }

    func copySettings() { RAWAdjustments.clipboard = adjustments }

    /// Pastes copied settings; white balance stays this file's own unless the copy changed it.
    func pasteSettings() {
        guard var a = RAWAdjustments.clipboard else { return }
        if a.temperature == nil { a.temperature = asShotTemperature }
        if a.tint == nil { a.tint = asShotTint }
        adjustments = a
    }

    /// Full-resolution export, saved to Photos and shown in the Photos tab.
    func export(captures: CaptureCoordinator, heif: Bool = false) async throws -> String {
        guard let image = RAWDeveloper.develop(url: url, adjustments, scale: 1, iso: iso, style: style, noise: noise),
              let data = RAWDeveloper.jpegData(image, context: context, heif: heif, quality: 0.95, maxPixel: nil)
        else { throw CocoaError(.fileWriteUnknown) }
        let name = url.deletingPathExtension().lastPathComponent + (heif ? "_edit.heic" : "_edit.jpg")
        try await captures.addExported(data: data, name: name, sourceDate: CaptureCoordinator.exifDate(url))
        return name
    }
}
