import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers
import AVFoundation
import EOSCore

/// Writes shots into the system Photos library and returns the new asset's id,
/// so the app can show the photo from Photos instead of keeping a second copy.
enum PhotoSaver {
    /// Asks for full access first (needed to show saved photos from Photos in the app);
    /// falls back to add-only so saving still works if the user refuses reading.
    static func ensureAccess() async -> Bool {
        let rw = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        if rw == .authorized || rw == .limited { return true }
        let add = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return add == .authorized || add == .limited
    }

    private final class IDBox: @unchecked Sendable { var id: String?; var albumID: String? }

    /// Settings: also put saved photos in an album of their own. iOS has no way for apps to
    /// save to the iCloud Shared Library (everything an app saves goes to the personal
    /// library), so the album is the way to move a batch there: open it in Photos, select all,
    /// then Move to Shared Library.
    static let albumKey = "importAlbumEnabled"
    static let albumName = "Canon Connect"
    private static let albumIDKey = "importAlbumID"

    static var albumEnabled: Bool { UserDefaults.standard.bool(forKey: albumKey) }

    /// The app's album, found by its saved id or its name. Needs read access; nil otherwise.
    private static func existingAlbum() -> PHAssetCollection? {
        guard PhotosLibrary.canRead else { return nil }
        if let id = UserDefaults.standard.string(forKey: albumIDKey),
           let found = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
            return found
        }
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title == %@", albumName)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: opts).firstObject
    }

    /// Adds the new asset to the album inside the same change block (creating the album once).
    private static func addToAlbum(_ placeholder: PHObjectPlaceholder?, existing: PHAssetCollection?, box: IDBox) {
        guard albumEnabled, PhotosLibrary.canRead, let placeholder else { return }
        if let existing {
            PHAssetCollectionChangeRequest(for: existing)?.addAssets([placeholder] as NSArray)
        } else {
            let create = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
            create.addAssets([placeholder] as NSArray)
            box.albumID = create.placeholderForCreatedAssetCollection.localIdentifier
        }
    }

    @discardableResult
    static func savePhoto(data: Data, uti: String?, creationDate: Date? = nil, fileName: String? = nil) async throws -> String? {
        let box = IDBox()
        let album = albumEnabled ? existingAlbum() : nil
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            if let creationDate { req.creationDate = creationDate }
            let opts = PHAssetResourceCreationOptions()
            opts.uniformTypeIdentifier = uti
            opts.originalFilename = fileName
            req.addResource(with: .photo, data: data, options: opts)
            box.id = req.placeholderForCreatedAsset?.localIdentifier
            addToAlbum(req.placeholderForCreatedAsset, existing: album, box: box)
        }
        if let a = box.albumID { UserDefaults.standard.set(a, forKey: albumIDKey) }
        return box.id
    }

    @discardableResult
    static func saveVideo(at url: URL) async throws -> String? {
        let box = IDBox()
        let album = albumEnabled ? existingAlbum() : nil
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            let opts = PHAssetResourceCreationOptions()
            opts.originalFilename = url.lastPathComponent
            req.addResource(with: .video, fileURL: url, options: opts)
            box.id = req.placeholderForCreatedAsset?.localIdentifier
            addToAlbum(req.placeholderForCreatedAsset, existing: album, box: box)
        }
        if let a = box.albumID { UserDefaults.standard.set(a, forKey: albumIDKey) }
        return box.id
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

/// Reads photos the app saved to Photos: thumbnails, full files on demand, delete.
enum PhotosLibrary {
    static var canRead: Bool {
        let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return s == .authorized || s == .limited
    }

    static func asset(_ id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// Which of these ids still exist (the user may have deleted some in Photos).
    static func existing(_ ids: [String]) -> Set<String> {
        guard !ids.isEmpty else { return [] }
        var found = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in
            found.insert(a.localIdentifier)
        }
        return found
    }

    static func image(_ id: String, maxPixel: Int) async -> UIImage? {
        guard let a = asset(id) else { return nil }
        let opts = PHImageRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .fast
        let size = CGSize(width: maxPixel, height: maxPixel)
        return await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
            PHImageManager.default().requestImage(for: a, targetSize: size, contentMode: .aspectFit, options: opts) { img, _ in
                c.resume(returning: img)
            }
        }
    }

    /// A video in Photos, ready for the system player (downloads from iCloud if needed).
    static func playerItem(_ id: String) async -> AVPlayerItem? {
        guard let a = asset(id) else { return nil }
        let opts = PHVideoRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .automatic
        return await withCheckedContinuation { (c: CheckedContinuation<AVPlayerItem?, Never>) in
            PHImageManager.default().requestPlayerItem(forVideo: a, options: opts) { item, _ in c.resume(returning: item) }
        }
    }

    /// Writes the asset's original file (the JPEG, CR3 or video the camera made) to `url`.
    static func export(_ id: String, kind: CapturedFileKind, to url: URL) async -> Bool {
        guard let a = asset(id) else { return false }
        let all = PHAssetResource.assetResources(for: a)
        let pick: PHAssetResource?
        if kind == .video {
            pick = all.first { $0.type == .video } ?? all.first { $0.type == .fullSizeVideo }
        } else if kind == .raw {
            pick = all.first { $0.type == .alternatePhoto } ?? all.first { $0.type == .photo }
        } else {
            // The current version: an edited photo has its edit in fullSizePhoto.
            pick = all.first { $0.type == .fullSizePhoto } ?? all.first { $0.type == .photo }
        }
        guard let res = pick else { return false }
        // Written beside the target and moved in when complete, so nobody sees a partial file.
        let fm = FileManager.default
        let temp = url.deletingLastPathComponent().appendingPathComponent(".partial-" + UUID().uuidString)
        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = true
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            PHAssetResourceManager.default().writeData(for: res, toFile: temp, options: opts) { error in
                if let error { DebugLog.note("Photos export failed: \(error.localizedDescription)") }
                c.resume(returning: error == nil)
            }
        }
        guard ok else { try? fm.removeItem(at: temp); return false }
        try? fm.removeItem(at: url)
        do {
            try fm.moveItem(at: temp, to: url)
            return true
        } catch {
            try? fm.removeItem(at: temp)
            return fm.fileExists(atPath: url.path)
        }
    }

    /// Deletes from Photos. iOS asks the user to confirm, and items go to Recently Deleted.
    static func delete(_ ids: [String]) async -> Bool {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        guard assets.count > 0 else { return true }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
            return true
        } catch {
            return false
        }
    }

    /// Photos (images) taken within a second of `date`, used to match old in-app copies to Photos.
    static func images(near date: Date, mediaType: PHAssetMediaType) -> [PHAsset] {
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                                     date.addingTimeInterval(-1) as NSDate, date.addingTimeInterval(1) as NSDate)
        var out: [PHAsset] = []
        PHAsset.fetchAssets(with: mediaType, options: opts).enumerateObjects { a, _, _ in out.append(a) }
        return out
    }

    /// Average colour of a tiny version of the picture, to tell a styled copy from its original.
    static func signature(of image: UIImage?) -> SIMD3<Double>? {
        guard let cg = image?.cgImage else { return nil }
        let w = 8, h = 8
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var sum = SIMD3<Double>(0, 0, 0)
        for i in 0..<(w * h) {
            sum += SIMD3(Double(px[i * 4]), Double(px[i * 4 + 1]), Double(px[i * 4 + 2]))
        }
        return sum / Double(w * h)
    }
}
