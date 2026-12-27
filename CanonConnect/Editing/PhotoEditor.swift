import Foundation
import Photos
import CoreImage
import UIKit

/// Edits photos in place in the iPhone's Photos library, the way the Photos app's own edits
/// work: the edited version replaces what you see, Photos keeps the original, and Edit >
/// Revert in the Photos app brings it back. iOS asks once per batch before the app may
/// change the photos. The alternative, saving a new photo, stays available everywhere.
@MainActor
enum PhotoEditor {
    static let formatID = "com.huynguyen305.canoncustomconnect.edit"
    /// Settings: true = edit the original in Photos, false = save a new photo.
    static let modeKey = "editInPlace"

    struct Job {
        let assetID: String
        /// A short name of the edit, stored with it ("Denoise", a style's name).
        let label: String
        /// Returns the edited picture, or nil to leave this photo untouched.
        let render: (CIImage) -> CIImage?
    }

    enum EditError: LocalizedError {
        case noAccess
        var errorDescription: String? { tr("Cần quyền truy cập toàn bộ Ảnh để sửa ảnh gốc.") }
    }

    /// Renders each job on top of the photo's current version and hands all results to Photos
    /// in one change, so iOS asks once. Returns the ids of the photos that were changed.
    static func applyInPlace(_ jobs: [Job], progress: ((Int, Int) -> Void)? = nil) async throws -> [String] {
        guard PhotosLibrary.canRead else { throw EditError.noAccess }
        let context = CIContext(options: [.cacheIntermediates: false])
        var outputs: [(PHAsset, PHContentEditingOutput, String)] = []
        for (i, job) in jobs.enumerated() {
            // Stopped before Photos was asked: nothing has changed yet.
            if Task.isCancelled { return [] }
            progress?(i + 1, jobs.count)
            guard let asset = PhotosLibrary.asset(job.assetID), let input = await input(for: asset),
                  let url = input.fullSizeImageURL else {
                DebugLog.note("Edit in place: no editing input for a photo")
                continue
            }
            let orientation = input.fullSizeImageOrientation
            let output = PHContentEditingOutput(contentEditingInput: input)
            let target = output.renderedContentURL
            let render = job.render
            let ok: Bool = await Task.detached(priority: .userInitiated) { () -> Bool in
                autoreleasepool { () -> Bool in
                    guard let file = CIImage(contentsOf: url) else { return false }
                    let image = file.oriented(forExifOrientation: orientation)
                    guard let edited = render(image),
                          let data = RAWDeveloper.jpegData(edited, context: context, heif: false, quality: 0.95, maxPixel: nil)
                    else { return false }
                    return (try? data.write(to: target, options: .atomic)) != nil
                }
            }.value
            guard ok else { continue }
            let info = ["app": "Canon Connect", "edit": job.label]
            output.adjustmentData = PHAdjustmentData(formatIdentifier: formatID, formatVersion: "1.0",
                                                     data: (try? JSONSerialization.data(withJSONObject: info)) ?? Data())
            outputs.append((asset, output, job.assetID))
        }
        guard !outputs.isEmpty else { return [] }
        try await PHPhotoLibrary.shared().performChanges {
            for (asset, output, _) in outputs {
                PHAssetChangeRequest(for: asset).contentEditingOutput = output
            }
        }
        DebugLog.note("Edit in place: \(outputs.count) photos changed")
        return outputs.map(\.2)
    }

    /// The photo as it looks now (earlier edits included), so a new edit goes on top.
    private static func input(for asset: PHAsset) async -> PHContentEditingInput? {
        let opts = PHContentEditingInputRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.canHandleAdjustmentData = { _ in false }
        return await withCheckedContinuation { (c: CheckedContinuation<PHContentEditingInput?, Never>) in
            asset.requestContentEditingInput(with: opts) { input, _ in c.resume(returning: input) }
        }
    }
}
