import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import UIKit
import EOSCore

struct CapturedItem: Identifiable, Hashable {
    let id: String
    let url: URL
    let kind: CapturedFileKind
    let date: Date
    var isStyledCopy: Bool { url.lastPathComponent.contains("_style") }
}

/// Pulls every new shot from the camera (JPEG first, RAW after), keeps a copy in the app,
/// saves to Photos, and writes an extra styled JPEG when a look is selected.
@MainActor
final class CaptureCoordinator: ObservableObject {
    @Published private(set) var items: [CapturedItem] = []
    @Published private(set) var pending = 0
    @Published var saveToPhotos = true
    /// Last transfer message. Clears itself after 4 s so it never covers live view for long.
    @Published var lastMessage: String? {
        didSet {
            guard let msg = lastMessage else { return }
            messageClear?.cancel()
            messageClear = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled, self?.lastMessage == msg else { return }
                self?.lastMessage = nil
            }
        }
    }
    private var messageClear: Task<Void, Never>?

    private var queue = TransferQueue()
    private var worker: Task<Void, Never>?
    private weak var session: CanonEOSSession?
    private let looks: LookStore
    private let ciContext = CIContext()

    static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Captures", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    init(looks: LookStore) {
        self.looks = looks
        reloadFromDisk()
    }

    func attach(_ session: CanonEOSSession) {
        self.session = session
        session.onNewObject = { [weak self] ref in self?.enqueue(ref) }
    }

    func enqueue(_ ref: CanonObjectRef) {
        guard ref.kind != .other else { return }
        queue.enqueue(ref)
        pending = queue.count
        if worker == nil {
            worker = Task { [weak self] in await self?.drain() }
        }
    }

    private func drain() async {
        while let ref = queue.dequeue() {
            pending = queue.count + 1
            await transfer(ref)
        }
        pending = 0
        worker = nil
    }

    private func transfer(_ ref: CanonObjectRef) async {
        guard let session else { return }
        do {
            let started = Date()
            let data = try await session.download(ref)
            let name = ref.name.isEmpty ? "IMG_\(ref.handle).\(ref.kind == .raw ? "CR3" : "JPG")" : ref.name
            let url = Self.folder.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            items.insert(CapturedItem(id: url.path, url: url, kind: ref.kind, date: Date()), at: 0)
            let secs = Date().timeIntervalSince(started)
            // Timing goes to the diagnostic log only; live view stays clear.
            DebugLog.note(String(format: "%@ arrived after %.1f s (%.1f MB)", name, secs, Double(data.count) / 1_048_576))

            let plan = SavePlan.make(kind: ref.kind, mode: looks.saveMode,
                                     styleActive: !looks.selection.isNeutral, saveToPhotos: saveToPhotos)
            if plan.saveOriginalToPhotos {
                try await PhotoSaver.savePhoto(data: data, uti: PhotoSaver.uti(forFileName: name))
            }
            if plan.makeStyledCopy {
                try await saveStyledCopy(of: data, baseName: (name as NSString).deletingPathExtension,
                                         toPhotos: plan.saveStyledToPhotos)
            }
        } catch {
            lastMessage = "Không tải được \(ref.name): \(error.localizedDescription)"
        }
    }

    private func saveStyledCopy(of jpeg: Data, baseName: String, toPhotos: Bool) async throws {
        guard let input = CIImage(data: jpeg, options: [.applyOrientationProperty: true]) else { return }
        let styled = looks.apply(input)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let out = ciContext.jpegRepresentation(of: styled, colorSpace: space,
                                                     options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92])
        else { return }
        let url = Self.folder.appendingPathComponent("\(baseName)_style.jpg")
        try out.write(to: url, options: .atomic)
        items.insert(CapturedItem(id: url.path, url: url, kind: .jpeg, date: Date()), at: 0)
        if toPhotos {
            try await PhotoSaver.savePhoto(data: out, uti: PhotoSaver.uti(forFileName: url.lastPathComponent))
        }
    }

    /// Applies the selected look to photos picked from the library (any camera or phone) and
    /// saves each styled JPEG to Photos with the original's shooting date. Originals stay as they are.
    /// Returns how many were saved.
    func styleLibraryPhotos(_ photos: [Data], progress: @escaping (Int) -> Void) async -> Int {
        var saved = 0
        for (i, data) in photos.enumerated() {
            progress(i + 1)
            guard let input = CIImage(data: data, options: [.applyOrientationProperty: true]) else { continue }
            let styled = looks.apply(input)
            let date = Self.shootingDate(of: data)
            let context = ciContext
            let out: Data? = await Task.detached(priority: .userInitiated) {
                guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
                return context.jpegRepresentation(of: styled, colorSpace: space,
                    options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92])
            }.value
            guard let out else { continue }
            do {
                try await PhotoSaver.savePhoto(data: out, uti: UTType.jpeg.identifier, creationDate: date)
                saved += 1
            } catch {
                lastMessage = "Không lưu được ảnh đã áp style: \(error.localizedDescription)"
            }
        }
        return saved
    }

    /// EXIF DateTimeOriginal ("yyyy:MM:dd HH:mm:ss", camera local time), if the file has one.
    nonisolated static func shootingDate(of data: Data) -> Date? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: text)
    }

    /// Adds a file downloaded from the card browser to the in-app library and, when
    /// "Lưu vào Ảnh" is on, to Photos. Card imports keep the original (no style applied).
    func importDownloaded(url: URL) async {
        let kind = CapturedFileKind.classify(name: url.lastPathComponent, format: nil)
        items.insert(CapturedItem(id: url.path, url: url, kind: kind, date: Self.exifDate(url) ?? Date()), at: 0)
        guard saveToPhotos, kind != .other else { return }
        do {
            if kind == .video {
                try await PhotoSaver.saveVideo(at: url)
            } else {
                let data = try Data(contentsOf: url)
                try await PhotoSaver.savePhoto(data: data, uti: PhotoSaver.uti(forFileName: url.lastPathComponent))
            }
        } catch {
            lastMessage = "Không lưu được \(url.lastPathComponent) vào Ảnh: \(error.localizedDescription)"
        }
    }

    // MARK: Library on the phone

    /// Removes files from the app's own library (not from Photos, not from the card).
    func deleteItems(_ ids: Set<String>) {
        for item in items where ids.contains(item.id) {
            try? FileManager.default.removeItem(at: item.url)
        }
        items.removeAll { ids.contains($0.id) }
        lastMessage = "Đã xoá \(ids.count) tệp khỏi app."
    }

    /// Copies files from the app's library into Photos. Returns how many were saved.
    func saveItemsToPhotos(_ chosen: [CapturedItem]) async -> Int {
        guard await PhotoSaver.ensureAccess() else { return 0 }
        var saved = 0
        for item in chosen {
            do {
                if item.kind == .video {
                    try await PhotoSaver.saveVideo(at: item.url)
                } else {
                    let data = try Data(contentsOf: item.url)
                    try await PhotoSaver.savePhoto(data: data, uti: PhotoSaver.uti(forFileName: item.url.lastPathComponent))
                }
                saved += 1
            } catch {
                DebugLog.note("Save \(item.url.lastPathComponent) to Photos failed: \(error.localizedDescription)")
            }
        }
        lastMessage = "Đã lưu \(saved)/\(chosen.count) tệp vào Ảnh."
        return saved
    }

    /// Shooting date from the file's EXIF (reads the header only), for grouping by day.
    nonisolated static func exifDate(_ url: URL) -> Date? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: text)
    }

    func reloadFromDisk() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        items = urls.compactMap { url in
            let kind = CapturedFileKind.classify(name: url.lastPathComponent, format: nil)
            guard kind != .other else { return nil }
            let date = Self.exifDate(url)
                ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return CapturedItem(id: url.path, url: url, kind: kind, date: date)
        }
        .sorted { $0.date > $1.date }
    }
}
