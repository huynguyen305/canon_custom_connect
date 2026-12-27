import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import UIKit
import Photos
import EOSCore

struct CapturedItem: Identifiable, Hashable {
    let id: String
    /// The file in the app, or for a photo kept only in Photos, the cache path it is copied to when needed.
    let url: URL
    let kind: CapturedFileKind
    let date: Date
    /// Set when the photo lives in the iPhone's Photos library and the app keeps no copy of its own.
    var assetID: String? = nil
    var name: String = ""
    /// ISO, shutter, aperture line, when known without reading the file again.
    var exif: String? = nil

    init(url: URL, kind: CapturedFileKind, date: Date) {
        self.id = url.path
        self.url = url
        self.kind = kind
        self.date = date
        self.name = url.lastPathComponent
    }

    init(assetID: String, name: String, kind: CapturedFileKind, date: Date, exif: String? = nil) {
        self.id = "ph:" + assetID
        self.url = CaptureCoordinator.cacheURL(assetID: assetID, name: name)
        self.kind = kind
        self.date = date
        self.assetID = assetID
        self.name = name
        self.exif = exif
    }

    var isStyledCopy: Bool { name.contains("_style") }
    var inPhotos: Bool { assetID != nil }
    var hasLocalFile: Bool { FileManager.default.fileExists(atPath: url.path) }
}

/// A photo saved to Photos that the app shows from there. Stored in Captures/.photos-links.json.
struct PhotosLink: Codable, Hashable {
    let assetID: String
    let name: String
    let date: Date
    /// Shooting info line, kept so the app needn't copy the file back from Photos to show it.
    var exif: String? = nil
}

/// Pulls every new shot from the camera (JPEG first, RAW after), saves to Photos, and writes an
/// extra styled JPEG when a look is selected. A file saved to Photos is not kept twice: the app
/// remembers the Photos id, drops its own copy and reads the photo back from Photos.
@MainActor
final class CaptureCoordinator: ObservableObject {
    @Published private(set) var items: [CapturedItem] = [] { didSet { nameIndex = nil } }
    /// Lower-cased file name (smaller copies folded to the original's stem) to capture dates.
    private var nameIndex: [String: [Date]]?
    @Published private(set) var pending = 0
    @Published var saveToPhotos = true
    /// Photos removed while browsing or comparing. They are hidden at once and deleted together,
    /// with one question, when the user closes the viewer. Undo takes them out again.
    @Published var bin: Set<String> = []
    /// The library without the photos waiting to be deleted.
    var visibleItems: [CapturedItem] { bin.isEmpty ? items : items.filter { !bin.contains($0.id) } }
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

    /// Recently used Photos files copied back for viewing, editing or sharing. Kept small and
    /// in Caches, which iOS may clear when space runs low.
    nonisolated static var cacheFolder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FromPhotos", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    nonisolated static func cacheURL(assetID: String, name: String) -> URL {
        let safe = assetID.prefix(36).replacingOccurrences(of: "/", with: "_")
        return cacheFolder.appendingPathComponent("\(safe)__\(name)")
    }

    /// Cache limit for copies of Photos files.
    nonisolated static let cacheLimit = 120 * 1_048_576

    private static var linksFile: URL { folder.appendingPathComponent(".photos-links.json") }
    private var links: [PhotosLink] = []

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
            await TransferActivity.run { await transfer(ref) }
        }
        pending = 0
        worker = nil
    }

    private func transfer(_ ref: CanonObjectRef) async {
        guard let session else { return }
        do {
            let started = Date()
            var data = try await session.download(ref)
            // Smaller JPEGs when chosen in Settings (RAW, HEIF and video keep their full size).
            if ref.kind == .jpeg, let edge = SaveSize.current.longEdge,
               let small = await CardBrowser.smallJPEG(from: data, maxPixel: edge) {
                data = small
            }
            let name = ref.name.isEmpty ? "IMG_\(ref.handle).\(ref.kind == .raw ? "CR3" : "JPG")" : ref.name
            let url = Self.folder.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            items.insert(CapturedItem(url: url, kind: ref.kind, date: Self.shootingDate(of: data) ?? Date()), at: 0)
            let secs = Date().timeIntervalSince(started)
            // Timing goes to the diagnostic log only; live view stays clear.
            DebugLog.note(String(format: "%@ arrived after %.1f s (%.1f MB)", name, secs, Double(data.count) / 1_048_576))

            let plan = SavePlan.make(kind: ref.kind, mode: looks.saveMode,
                                     styleActive: !looks.selection.isNeutral, saveToPhotos: saveToPhotos)
            if plan.saveOriginalToPhotos {
                let id = try await PhotoSaver.savePhoto(data: data, uti: PhotoSaver.uti(forFileName: name), fileName: name)
                adopt(url: url, kind: ref.kind, assetID: id)
            }
            if plan.makeStyledCopy {
                try await saveStyledCopy(of: data, baseName: (name as NSString).deletingPathExtension,
                                         toPhotos: plan.saveStyledToPhotos)
            }
        } catch {
            lastMessage = tr("Không tải được %@: %@", "\(ref.name)", "\(error.localizedDescription)")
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
        items.insert(CapturedItem(url: url, kind: .jpeg, date: Self.shootingDate(of: jpeg) ?? Date()), at: 0)
        if toPhotos {
            let id = try await PhotoSaver.savePhoto(data: out, uti: PhotoSaver.uti(forFileName: url.lastPathComponent),
                                                    fileName: url.lastPathComponent)
            adopt(url: url, kind: .jpeg, assetID: id)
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
                lastMessage = tr("Không lưu được ảnh đã áp style: %@", "\(error.localizedDescription)")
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
        items.insert(CapturedItem(url: url, kind: kind, date: Self.exifDate(url) ?? Date()), at: 0)
        guard saveToPhotos, kind != .other else { return }
        do {
            let id: String?
            if kind == .video {
                id = try await PhotoSaver.saveVideo(at: url)
            } else {
                let data = try Data(contentsOf: url)
                id = try await PhotoSaver.savePhoto(data: data, uti: PhotoSaver.uti(forFileName: url.lastPathComponent),
                                                    fileName: url.lastPathComponent)
            }
            adopt(url: url, kind: kind, assetID: id)
        } catch {
            lastMessage = tr("Không lưu được %@ vào Ảnh: %@", "\(url.lastPathComponent)", "\(error.localizedDescription)")
        }
    }

    // MARK: Library on the phone

    /// A file the app made (RAW conversion, denoised copy): kept in the library, saved to Photos
    /// when allowed, and then shown from Photos like any other shot.
    func addExported(data: Data, name: String, sourceDate: Date?) async throws {
        var url = Self.folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
            url = Self.folder.appendingPathComponent("\(base)_\(Int(Date().timeIntervalSince1970)).\(ext)")
        }
        try data.write(to: url, options: .atomic)
        let kind = CapturedFileKind.classify(name: url.lastPathComponent, format: nil)
        items.insert(CapturedItem(url: url, kind: kind, date: sourceDate ?? Date()), at: 0)
        guard await PhotoSaver.ensureAccess() else { return }
        let id = try await PhotoSaver.savePhoto(data: data, uti: PhotoSaver.uti(forFileName: url.lastPathComponent),
                                                creationDate: sourceDate, fileName: url.lastPathComponent)
        adopt(url: url, kind: kind, assetID: id)
    }

    /// After a file is safely in Photos: drop the app's own copy and show it from Photos.
    /// The fresh file moves into the small cache so the newest shot still opens instantly.
    /// Without permission to read Photos the app keeps its copy, so nothing disappears from the tab.
    private func adopt(url: URL, kind: CapturedFileKind, assetID: String?) {
        guard let assetID, PhotosLibrary.canRead else { return }
        let item = CapturedItem(assetID: assetID, name: url.lastPathComponent, kind: kind,
                                date: items.first { $0.id == url.path }?.date ?? Self.exifDate(url) ?? Date(),
                                exif: PhotoMeta.summaryLine(url: url))
        let fm = FileManager.default
        try? fm.removeItem(at: item.url)
        if (try? fm.moveItem(at: url, to: item.url)) == nil { try? fm.removeItem(at: url) }
        links.append(PhotosLink(assetID: assetID, name: item.name, date: item.date, exif: item.exif))
        saveLinks()
        if let i = items.firstIndex(where: { $0.id == url.path }) { items[i] = item } else { items.insert(item, at: 0) }
        Self.pruneCache()
    }

    private var exifLines: [String: String] = [:]

    /// The info line for an item: stored, cached, read from the file, or (for an old Photos item)
    /// read after copying it back once; then remembered.
    func exifLine(for item: CapturedItem, fetch: Bool) async -> String? {
        // Lines saved before CR3 ISO was read correctly have no ISO: read those again.
        if let e = item.exif ?? exifLines[item.id], e.contains("ISO") || item.kind == .video { return e }
        var line: String?
        if item.hasLocalFile {
            line = PhotoMeta.summaryLine(url: item.url)
        } else if fetch, item.inPhotos, let url = await ensureLocal(item) {
            line = PhotoMeta.summaryLine(url: url)
        }
        guard let line else { return nil }
        exifLines[item.id] = line
        if let id = item.assetID, let i = links.firstIndex(where: { $0.assetID == id }) {
            links[i].exif = line
            saveLinks()
        }
        return line
    }

    /// Copies from Photos that are still being written, so a second caller waits for the same
    /// copy instead of reading a half-written file or starting another copy over it.
    private var exports: [URL: Task<Bool, Never>] = [:]

    /// Bumped for a photo edited in place, so thumbnails and viewers load it again.
    @Published private(set) var editStamps: [String: Int] = [:]

    /// After an in-place edit: the cached copy is the old version, so it goes, and views reload.
    func didEditInPlace(_ assetIDs: [String]) {
        let ids = Set(assetIDs)
        for item in items where item.assetID.map(ids.contains) == true {
            try? FileManager.default.removeItem(at: item.url)
            editStamps[item.id, default: 0] += 1
        }
    }

    /// Whether the library already holds this camera file: same name (or a smaller copy of it,
    /// "IMG_0001_3MP.jpg") taken within a few seconds of the same time.
    func hasImported(name: String, date: Date?) -> Bool {
        if nameIndex == nil {
            var idx: [String: [Date]] = [:]
            for item in items {
                idx[item.name.lowercased(), default: []].append(item.date)
                // "IMG_0001_3MP.jpg" is a smaller copy of IMG_0001.JPG or .CR3.
                let n = item.name.lowercased()
                if n.hasSuffix("mp.jpg"), let r = n.range(of: "_", options: .backwards) {
                    idx["small:" + String(n[..<r.lowerBound]), default: []].append(item.date)
                }
            }
            nameIndex = idx
        }
        let n = name.lowercased()
        let base = (n as NSString).deletingPathExtension
        let ext = (n as NSString).pathExtension
        var dates = nameIndex?[n] ?? []
        if ext != "mp4", ext != "mov" { dates += nameIndex?["small:" + base] ?? [] }
        guard !dates.isEmpty else { return false }
        guard let date else { return true }
        return dates.contains { abs($0.timeIntervalSince(date)) < 5 }
    }

    /// Makes sure the item's file exists on disk (copies it back from Photos if needed).
    func ensureLocal(_ item: CapturedItem) async -> URL? {
        if let running = exports[item.url] { return await running.value ? item.url : nil }
        if item.hasLocalFile {
            Self.touch(item.url)
            return item.url
        }
        guard let id = item.assetID else { return nil }
        let url = item.url, kind = item.kind
        let copy = Task { await PhotosLibrary.export(id, kind: kind, to: url) }
        exports[url] = copy
        let ok = await copy.value
        exports[url] = nil
        if ok { Self.touch(url) }
        DebugLog.note("Copied \(item.name) from Photos: \(ok ? "ok" : "failed"), on disk \(item.hasLocalFile)")
        guard ok else {
            lastMessage = tr("Không đọc được %@ từ Ảnh.", "\(item.name)")
            return nil
        }
        Self.pruneCache(keeping: item.url)
        return item.url
    }

    /// Removes items. Files kept only in the app are deleted from the app; photos kept in
    /// Photos are deleted from Photos (iOS asks to confirm, and they go to Recently Deleted).
    /// Photos on the camera card are not touched.
    /// Everything goes to Photos in one request, so iOS asks once. Files that exist only in the
    /// app are removed after iOS allowed the request: if the user says no, nothing is lost.
    /// Returns false when nothing was deleted.
    @discardableResult
    func deleteItems(_ ids: Set<String>) async -> Bool {
        defer { bin = [] }
        let chosen = items.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return false }
        let inPhotos = chosen.compactMap(\.assetID)
        if !inPhotos.isEmpty {
            guard await PhotosLibrary.delete(inPhotos) else {
                lastMessage = tr("Chưa xoá gì.")
                return false
            }
            let gone = Set(inPhotos)
            links.removeAll { gone.contains($0.assetID) }
            saveLinks()
        }
        for item in chosen { try? FileManager.default.removeItem(at: item.url) }
        let removed = Set(chosen.map(\.id))
        items.removeAll { removed.contains($0.id) }
        lastMessage = tr("Đã xoá %@ tệp.", "\(removed.count)")
        return true
    }

    /// Moves app-only files into Photos (and then shows them from there). Returns how many were saved.
    func saveItemsToPhotos(_ chosen: [CapturedItem]) async -> Int {
        guard await PhotoSaver.ensureAccess() else { return 0 }
        var saved = 0
        let todo = chosen.filter { !$0.inPhotos }
        for item in todo {
            do {
                let id: String?
                if item.kind == .video {
                    id = try await PhotoSaver.saveVideo(at: item.url)
                } else {
                    let data = try Data(contentsOf: item.url)
                    id = try await PhotoSaver.savePhoto(data: data, uti: PhotoSaver.uti(forFileName: item.name), fileName: item.name)
                }
                adopt(url: item.url, kind: item.kind, assetID: id)
                saved += 1
            } catch {
                DebugLog.note("Save \(item.name) to Photos failed: \(error.localizedDescription)")
            }
        }
        lastMessage = todo.isEmpty ? tr("Các tệp này đã có trong Ảnh.") : tr("Đã lưu %@/%@ tệp vào Ảnh.", "\(saved)", "\(todo.count)")
        return saved
    }

    /// Old versions kept a copy in the app as well as in Photos. Finds app files that already
    /// have a matching photo in Photos (same shooting time, size and type; for a styled copy
    /// and its original, the closer colours) and switches them to the Photos copy.
    /// Returns how many app copies were removed and how much space that freed.
    func removeDuplicateCopies() async -> (count: Int, bytes: Int64) {
        guard await PhotoSaver.ensureAccess(), PhotosLibrary.canRead else { return (0, 0) }
        var taken = Set(links.map(\.assetID))
        var count = 0
        var bytes: Int64 = 0
        for item in items where !item.inPhotos && item.kind != .other && item.kind != .video {
            guard let date = Self.exifDate(item.url) else { continue }
            var candidates = PhotosLibrary.images(near: date, mediaType: .image).filter { !taken.contains($0.localIdentifier) }
            let isRaw = item.kind == .raw
            candidates = candidates.filter { a in
                let types = PHAssetResource.assetResources(for: a).map { $0.uniformTypeIdentifier.lowercased() }
                return isRaw ? types.contains { $0.contains("raw") || $0.contains("cr3") || $0.contains("cr2") }
                             : types.contains { $0.contains("jpeg") || $0.contains("heic") }
            }
            if !isRaw, let size = Self.pixelSize(item.url) {
                candidates = candidates.filter {
                    ($0.pixelWidth == size.0 && $0.pixelHeight == size.1) || ($0.pixelWidth == size.1 && $0.pixelHeight == size.0)
                }
            }
            guard !candidates.isEmpty else { continue }
            var match = candidates[0]
            if candidates.count > 1 {
                guard let mine = PhotosLibrary.signature(of: await Thumbnail.load(item.url, maxPixel: 64)) else { continue }
                var best = Double.infinity
                for a in candidates {
                    guard let theirs = PhotosLibrary.signature(of: await PhotosLibrary.image(a.localIdentifier, maxPixel: 64)) else { continue }
                    let d = mine - theirs
                    let dist = (d * d).sum()
                    if dist < best { best = dist; match = a }
                }
                guard best < 400 else { continue }
            }
            let size = (try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            taken.insert(match.localIdentifier)
            adopt(url: item.url, kind: item.kind, assetID: match.localIdentifier)
            count += 1
            bytes += size
        }
        Self.pruneCache()
        lastMessage = count == 0 ? tr("Không có bản trùng nào.") : tr("Đã bỏ %@ bản trùng trong app.", "\(count)")
        return (count, bytes)
    }

    nonisolated static func pixelSize(_ url: URL) -> (Int, Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    /// Keeps the Photos copy cache under its limit, newest files first.
    /// Marks a cached copy as just used. A copy from Photos keeps the photo's own old date,
    /// which made the cache treat a file copied a second ago as the oldest one.
    nonisolated static func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    /// Trims the cache to its limit, oldest use first. Files used in the last 15 minutes are
    /// never removed (a photo open in an editor still needs its file). Files are compared by
    /// name: the folder listing spells the path differently (/private/var...) from our URLs.
    nonisolated static func pruneCache(keeping keep: URL? = nil) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? fm.contentsOfDirectory(at: cacheFolder, includingPropertiesForKeys: Array(keys))) ?? []
        let sorted = files.compactMap { url -> (URL, Date, Int)? in
            guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, v.contentModificationDate ?? .distantPast, v.fileSize ?? 0)
        }.sorted { $0.1 > $1.1 }
        let recent = Date().addingTimeInterval(-15 * 60)
        var total = 0
        var removed = 0
        for (url, date, size) in sorted {
            total += size
            guard total > cacheLimit, url.lastPathComponent != keep?.lastPathComponent, date < recent else { continue }
            if (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        if removed > 0 { DebugLog.note("Photos cache: removed \(removed) old copies") }
    }

    /// Space the app's own copies use (files not in Photos, plus the cache).
    var appStorageBytes: Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        for dir in [Self.folder, Self.cacheFolder] {
            for url in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? [] {
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }

    private func loadLinks() {
        guard let data = try? Data(contentsOf: Self.linksFile),
              let list = try? JSONDecoder().decode([PhotosLink].self, from: data) else { links = []; return }
        links = list
    }

    private func saveLinks() {
        if let data = try? JSONEncoder().encode(links) { try? data.write(to: Self.linksFile, options: .atomic) }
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

    /// Rebuilds the list from the app's own files and the photos it saved to Photos.
    /// Photos the user deleted in the Photos app drop out of the list.
    func reloadFromDisk() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var list: [CapturedItem] = urls.compactMap { url in
            let kind = CapturedFileKind.classify(name: url.lastPathComponent, format: nil)
            guard kind != .other else { return nil }
            let date = Self.exifDate(url)
                ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return CapturedItem(url: url, kind: kind, date: date)
        }
        loadLinks()
        if PhotosLibrary.canRead {
            let alive = PhotosLibrary.existing(links.map(\.assetID))
            let before = links.count
            links.removeAll { !alive.contains($0.assetID) }
            if links.count != before { saveLinks() }
        }
        list += links.map {
            CapturedItem(assetID: $0.assetID, name: $0.name,
                         kind: CapturedFileKind.classify(name: $0.name, format: nil), date: $0.date, exif: $0.exif)
        }
        items = list.sorted { $0.date > $1.date }
    }
}
