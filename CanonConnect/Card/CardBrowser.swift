import Foundation
import ImageCaptureCore
import UIKit

/// Lists photos already on the memory card through ImageCaptureCore's catalog
/// and downloads the ones the user picks. Works over USB only.
@MainActor
final class CardBrowser: ObservableObject {
    struct Entry: Identifiable {
        let id: ObjectIdentifier
        let file: ICCameraFile
        var name: String { file.name ?? "?" }
        var size: Int64 { file.fileSize }
        var date: Date? { file.creationDate }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var thumbnails: [ObjectIdentifier: UIImage] = [:]
    @Published private(set) var downloading: Set<ObjectIdentifier> = []
    @Published var message: String?

    private weak var camera: ICCameraDevice?

    func attach(_ camera: ICCameraDevice) {
        self.camera = camera
        refresh()
    }

    func detach() {
        camera = nil
        entries = []
        thumbnails = [:]
    }

    func refresh() {
        guard let camera else { return }
        let files = (camera.mediaFiles ?? []).compactMap { $0 as? ICCameraFile }
        entries = files
            .map { Entry(id: ObjectIdentifier($0), file: $0) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    func loadThumbnail(_ entry: Entry) {
        guard thumbnails[entry.id] == nil else { return }
        entry.file.requestThumbnailData(options: nil) { [weak self] data, _ in
            guard let data, let image = UIImage(data: data) else { return }
            Task { @MainActor in self?.thumbnails[entry.id] = image }
        }
    }

    func download(_ entry: Entry, completion: @escaping (URL) -> Void) {
        downloading.insert(entry.id)
        let options: [ICDownloadOption: Any] = [
            .downloadsDirectoryURL: CaptureCoordinator.folder,
            .overwrite: true,
        ]
        _ = entry.file.requestDownload(options: options) { [weak self] filename, error in
            Task { @MainActor in
                self?.downloading.remove(entry.id)
                if let error {
                    self?.message = "Không tải được \(entry.name): \(error.localizedDescription)"
                } else if let filename {
                    completion(CaptureCoordinator.folder.appendingPathComponent(filename))
                }
            }
        }
    }
}
