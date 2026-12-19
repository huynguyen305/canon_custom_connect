import Foundation
import Photos
import UniformTypeIdentifiers

/// Writes shots into the system Photos library (add-only permission).
enum PhotoSaver {
    static func ensureAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
    }

    static func savePhoto(data: Data, uti: String?) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            let opts = PHAssetResourceCreationOptions()
            opts.uniformTypeIdentifier = uti
            req.addResource(with: .photo, data: data, options: opts)
        }
    }

    /// Saves a photo with an explicit date, so a styled copy of an old picture sits next to it.
    static func savePhoto(data: Data, uti: String?, creationDate: Date?) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            req.creationDate = creationDate
            let opts = PHAssetResourceCreationOptions()
            opts.uniformTypeIdentifier = uti
            req.addResource(with: .photo, data: data, options: opts)
        }
    }

    static func saveVideo(at url: URL) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            req.addResource(with: .video, fileURL: url, options: nil)
        }
    }

    static func uti(forFileName name: String) -> String? {
        switch (name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": return UTType.jpeg.identifier
        case "heic", "hif", "heif": return UTType.heic.identifier
        case "cr3": return "com.canon.cr3-raw-image"
        case "cr2": return "com.canon.cr2-raw-image"
        default: return nil
        }
    }
}
