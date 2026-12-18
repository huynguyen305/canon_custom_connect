import Foundation
import ImageCaptureCore
import UIKit
import EOSCore

/// Lists photos already on the memory card through ImageCaptureCore's catalog,
/// groups them by day, and imports the ones the user picks. Works over USB only.
@MainActor
final class CardBrowser: ObservableObject {
    struct Entry: Identifiable {
        let id: ObjectIdentifier
        let file: ICCameraFile
        var name: String { file.name ?? "?" }
        var size: Int64 { file.fileSize }
        var date: Date? { file.creationDate }
        var kind: CapturedFileKind { CapturedFileKind.classify(name: file.name, format: nil) }
    }

    struct Day: Identifiable {
        let id: String
        let date: Date?
        let entries: [Entry]
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all = "Tất cả"
        case jpeg = "JPEG"
        case raw = "RAW"
        case video = "Video"
        var id: String { rawValue }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var thumbnails: [ObjectIdentifier: UIImage] = [:]
    @Published private(set) var downloading: Set<ObjectIdentifier> = []
    @Published private(set) var imported: Set<String> = []
    @Published var selected: Set<ObjectIdentifier> = []
    @Published var filter: Filter = .all
    @Published var message: String?
    /// Batch import progress: (done, total). nil when idle.
    @Published private(set) var progress: (done: Int, total: Int)?

    private weak var camera: ICCameraDevice?
    private var importTask: Task<Void, Never>?

    var days: [Day] {
        let visible = entries.filter { e in
            switch filter {
            case .all: return true
            case .jpeg: return e.kind == .jpeg || e.kind == .heif
            case .raw: return e.kind == .raw
            case .video: return e.kind == .video
            }
        }
        return DayGrouping.group(visible) { $0.date }.map { g in
            Day(id: g.day.map { String($0.timeIntervalSince1970) } ?? "undated", date: g.day, entries: g.items)
        }
    }

    func attach(_ camera: ICCameraDevice) {
        self.camera = camera
        refresh()
    }

    func detach() {
        importTask?.cancel()
        camera = nil
        entries = []
        thumbnails = [:]
        previews = [:]
        selected = []
        progress = nil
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

    /// Larger preview for the viewer, read from the camera without saving anything to the phone.
    /// Uses the image's embedded preview, so it is quick even for RAW files.
    @Published private(set) var previews: [ObjectIdentifier: UIImage] = [:]

    func loadPreview(_ entry: Entry) {
        guard previews[entry.id] == nil, entry.kind != .video else { return }
        loadThumbnail(entry)
        let options: [ICCameraItemThumbnailOption: Any] = [.imageSourceThumbnailMaxPixelSize: 2048]
        entry.file.requestThumbnailData(options: options) { [weak self] data, error in
            Task { @MainActor in
                if let data, let image = UIImage(data: data) {
                    self?.previews[entry.id] = image
                } else if let error {
                    DebugLog.note("Preview \(entry.name) failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Keeps memory in check when the viewer moves on.
    func dropPreviews(except keep: Set<ObjectIdentifier>) {
        previews = previews.filter { keep.contains($0.key) }
    }

    // MARK: Selection

    func toggle(_ entry: Entry) {
        if selected.contains(entry.id) { selected.remove(entry.id) } else { selected.insert(entry.id) }
    }

    func isWholeDaySelected(_ day: Day) -> Bool {
        !day.entries.isEmpty && day.entries.allSatisfy { selected.contains($0.id) }
    }

    func toggleDay(_ day: Day) {
        if isWholeDaySelected(day) {
            day.entries.forEach { selected.remove($0.id) }
        } else {
            day.entries.forEach { selected.insert($0.id) }
        }
    }

    // MARK: Import

    /// Downloads the selected files one after another (the camera handles one transfer at a time
    /// best), JPEGs before RAWs, and hands each finished file to `completion`.
    func importSelected(completion: @escaping (URL) async -> Void) {
        let queue = entries.filter { selected.contains($0.id) }.sorted { $0.kind < $1.kind }
        guard !queue.isEmpty, importTask == nil else { return }
        progress = (0, queue.count)
        message = nil
        importTask = Task { [weak self] in
            var failures = 0
            for (i, entry) in queue.enumerated() {
                if Task.isCancelled { break }
                guard let self else { return }
                if let url = await self.downloadAsync(entry) {
                    await completion(url)
                    self.imported.insert(entry.name)
                    self.selected.remove(entry.id)
                } else {
                    failures += 1
                }
                self.progress = (i + 1, queue.count)
            }
            guard let self else { return }
            self.message = failures == 0
                ? "Đã nhập \(queue.count) tệp."
                : "Đã nhập \(queue.count - failures) tệp, \(failures) tệp lỗi."
            self.progress = nil
            self.importTask = nil
        }
    }

    func cancelImport() {
        importTask?.cancel()
    }

    func download(_ entry: Entry, completion: @escaping (URL) async -> Void) {
        Task {
            if let url = await downloadAsync(entry) {
                await completion(url)
                imported.insert(entry.name)
            }
        }
    }

    private func downloadAsync(_ entry: Entry) async -> URL? {
        downloading.insert(entry.id)
        defer { downloading.remove(entry.id) }
        let options: [ICDownloadOption: Any] = [
            .downloadsDirectoryURL: CaptureCoordinator.folder,
            .overwrite: true,
        ]
        return await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
            _ = entry.file.requestDownload(options: options) { [weak self] filename, error in
                Task { @MainActor in
                    if let error {
                        self?.message = "Không tải được \(entry.name): \(error.localizedDescription)"
                        cont.resume(returning: nil)
                    } else if let filename {
                        cont.resume(returning: CaptureCoordinator.folder.appendingPathComponent(filename))
                    } else {
                        cont.resume(returning: nil)
                    }
                }
            }
        }
    }
}
