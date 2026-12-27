import Foundation
import ImageCaptureCore
import ImageIO
import UniformTypeIdentifiers
import UIKit
import EOSCore

/// Lists photos already on the memory card, groups them by day, shows thumbnails and previews,
/// and imports the ones the user picks.
///
/// Two backends:
/// - USB: ImageCaptureCore's catalog (`ICCameraFile`).
/// - Wi-Fi (v0.5.3): PTP over the PTP/IP link. Since v0.6.1 the list comes from Canon's
///   GetObjectInfoEx, one request per folder; older path (GetObjectHandles + GetObjectInfo per
///   file) is the fallback. GetThumb for thumbnails, only for days the user opens.
///   ImageCaptureCore does not see Wi-Fi cameras.
/// - USB (v0.6.2): the same GetObjectInfoEx index over the session's PTP link, so the list
///   appears without waiting for ImageCaptureCore to walk the card; downloads still go through
///   ImageCaptureCore when its catalog has the file. Its catalog is the fallback list.
///   The list fills in as it is read, newest folder first. Thumbnails load newest-requested first
///   and are cached on the phone, so a second visit is quick.
@MainActor
final class CardBrowser: ObservableObject {
    struct Entry: Identifiable {
        enum Source {
            /// From ImageCaptureCore's catalog (USB fallback).
            case usb(ICCameraFile)
            /// A PTP object handle, read over Wi-Fi or over the USB session's PTP link.
            case ptp(handle: UInt32)
        }
        let id: String
        let source: Source
        let name: String
        let size: Int64
        let date: Date?
        var kind: CapturedFileKind { CapturedFileKind.classify(name: name, format: nil) }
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
    @Published private(set) var thumbnails: [String: UIImage] = [:]
    @Published private(set) var downloading: Set<String> = []
    @Published private(set) var imported: Set<String> = []
    /// Card files imported before, kept between sessions: "name|size". The size tells two
    /// files with the same name apart (Canon restarts numbering after 9999 and on new cards).
    @Published private(set) var ledger: Set<String> = CardBrowser.loadLedger()

    static func ledgerKey(_ e: Entry) -> String { "\(e.name)|\(e.size)" }

    /// Whether this card file was imported to the phone before (in any session).
    func wasImported(_ e: Entry) -> Bool { ledger.contains(Self.ledgerKey(e)) || imported.contains(e.name) }

    private static var ledgerURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("card-imports.json")
    }

    private static func loadLedger() -> Set<String> {
        guard let data = try? Data(contentsOf: ledgerURL), let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(list)
    }

    private func remember(_ e: Entry) {
        imported.insert(e.name)
        ledger.insert(Self.ledgerKey(e))
        if let data = try? JSONEncoder().encode(Array(ledger)) { try? data.write(to: Self.ledgerURL, options: .atomic) }
    }
    @Published var selected: Set<String> = []
    /// Files removed while browsing, deleted together with one question when the viewer closes.
    @Published var bin: Set<String> = []
    @Published var filter: Filter = .all
    @Published var message: String?
    /// Batch import progress: (done, total). nil when idle.
    @Published private(set) var progress: (done: Int, total: Int)?
    /// Wi-Fi listing progress: files read so far. nil when idle.
    @Published private(set) var listing: Int?
    /// Larger preview for the viewer, read without saving anything to the phone.
    @Published private(set) var previews: [String: UIImage] = [:]

    var isWiFi: Bool { transport != nil }
    var isAttached: Bool { transport != nil || camera != nil }
    /// The PTP link used for listing, thumbnails, previews and downloads of `.ptp` entries.
    private var link: PTPTransport? { transport ?? usbPTP }
    /// USB lists the card with the same one-request-per-folder index as Wi-Fi. If the camera
    /// refuses it, ImageCaptureCore's catalog is used instead.
    private var usbIndexFailed = false
    private var usesUSBIndex: Bool { camera != nil && usbPTP != nil && !usbIndexFailed }
    private var refreshTask: Task<Void, Never>?

    /// Catalog changes come one file at a time while ImageCaptureCore reads the card; rebuilding
    /// and sorting the whole list for each was slow. Coalesce them and skip when not attached.
    func scheduleRefresh() {
        guard camera != nil, refreshTask == nil else { return }
        // With the fast index, ImageCaptureCore's first pass over the card (one change per file)
        // is not needed; later changes (new shots) still refresh the list.
        if usesUSBIndex, (camera?.contentCatalogPercentCompleted ?? 100) < 100 { return }
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            self?.refreshTask = nil
            self?.refresh()
        }
    }

    private weak var camera: ICCameraDevice?
    private var transport: PTPTransport?
    /// USB: the session's PTP link, used for thumbnails ImageCaptureCore does not give (videos).
    private var usbPTP: PTPTransport?
    private var loggedVideos = -1
    private var loggedFiles = 0
    private var importTask: Task<Void, Never>?
    private var listTask: Task<Void, Never>?
    private var thumbTask: Task<Void, Never>?
    private var thumbQueue: [Entry] = []
    private var previewLoading: Set<String> = []
    /// Last full files read over Wi-Fi for previews, reused when the user then saves them.
    private var originals: [(id: String, data: Data)] = []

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

    // MARK: Attach

    func attach(_ camera: ICCameraDevice, ptp: PTPTransport? = nil) {
        detach()
        self.camera = camera
        usbPTP = ptp
        refresh()
    }

    /// Wi-Fi: browse the card through PTP commands on the session's link.
    func attach(transport: PTPTransport) {
        detach()
        self.transport = transport
        refresh()
    }

    func detach() {
        importTask?.cancel()
        listTask?.cancel()
        thumbTask?.cancel()
        importTask = nil
        listTask = nil
        thumbTask = nil
        thumbQueue = []
        camera = nil
        transport = nil
        usbPTP = nil
        usbIndexFailed = false
        entries = []
        thumbnails = [:]
        previews = [:]
        previewLoading = []
        originals = []
        selected = []
        progress = nil
        listing = nil
    }

    func refresh() {
        if usesUSBIndex {
            listOverPTP()
        } else if let camera {
            let files = (camera.mediaFiles ?? []).compactMap { $0 as? ICCameraFile }
            entries = files
                .map { f in
                    Entry(id: "usb:\(ObjectIdentifier(f).hashValue)", source: .usb(f), name: f.name ?? "?",
                          size: f.fileSize, date: f.creationDate)
                }
                .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            let videos = entries.filter { $0.kind == .video }.count
            if videos != loggedVideos || entries.count / 100 != loggedFiles / 100 {
                DebugLog.note("Card over USB: \(entries.count) files, \(videos) videos")
                loggedVideos = videos
                loggedFiles = entries.count
            }
        } else if transport != nil {
            listOverPTP()
        }
    }

    // MARK: Wi-Fi listing

    private func listOverPTP() {
        guard let t = link, listTask == nil else { return }
        let usb = transport == nil
        let tag = usb ? "USB" : "Wi-Fi"
        listing = 0
        message = nil
        listTask = Task { [weak self] in
            var found: [Entry] = []
            var lastPublish = Date.distantPast
            @MainActor func publish(_ force: Bool = false) {
                guard let self, force || Date().timeIntervalSince(lastPublish) > 0.6 else { return }
                lastPublish = Date()
                self.entries = found.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
                self.listing = found.count
            }
            do {
                let storages = PTPObjectInfo.uint32Array(try await t.run(PTPOp.getStorageIDs))
                    .filter { $0 & 0xFFFF != 0 } // logical storage present (card inserted)
                if storages.isEmpty { self?.message = tr("Máy ảnh không báo thẻ nhớ nào.") }
                var fast = true
                var clockOffset: TimeInterval?
                for storage in storages {
                    // Fast path: one GetObjectInfoEx per folder gives every file's name, size and
                    // date at once (EOS Utility reads the card this way). Falls back to one
                    // GetObjectInfo per file if the camera refuses it or the reply is unexpected.
                    if fast {
                        var folders: [UInt32] = [0xFFFF_FFFF]
                        var files: [CanonFolderEntry] = []
                        var ok = true
                        while let parent = folders.popLast() {
                            if Task.isCancelled { return }
                            guard let data = try? await t.run(CanonOp.getObjectInfoEx, [storage, parent, 0x0010_0000]),
                                  let list = CanonFolderList.parse(data) else { ok = false; break }
                            for e in list {
                                if e.isFolder {
                                    folders.append(e.handle)
                                } else if CapturedFileKind.classify(name: e.filename, format: e.format) != .other {
                                    files.append(e)
                                }
                            }
                        }
                        if ok {
                            if clockOffset == nil {
                                clockOffset = await Self.clockOffset(t, probe: files.max { $0.handle < $1.handle })
                            }
                            let offset = clockOffset ?? -TimeInterval(TimeZone.current.secondsFromGMT())
                            for e in files {
                                found.append(Entry(id: "ptp:\(storage):\(e.handle)", source: .ptp(handle: e.handle),
                                                   name: e.filename, size: Int64(e.size),
                                                   date: CanonFolderList.date(e.time, offset: offset)))
                            }
                            publish(true)
                            DebugLog.note("Card over \(tag): \(files.count) files indexed with GetObjectInfoEx")
                            continue
                        }
                        fast = false
                        if usb {
                            // ImageCaptureCore's catalog beats reading file by file over USB.
                            DebugLog.note("Card over USB: GetObjectInfoEx not usable, using ImageCaptureCore's list")
                            self?.usbIndexFailed = true
                            self?.listing = nil
                            self?.listTask = nil
                            self?.refresh()
                            return
                        }
                        DebugLog.note("Card over Wi-Fi: GetObjectInfoEx not usable, reading file by file")
                    }
                    var folders: [(UInt32, String)] = [(0xFFFF_FFFF, "")]
                    while let (parent, _) = folders.popLast() {
                        if Task.isCancelled { return }
                        let handles = PTPObjectInfo.uint32Array(
                            try await t.run(PTPOp.getObjectHandles, [storage, 0, parent]))
                        var subfolders: [(UInt32, String)] = []
                        // Higher handles are usually newer: read them first so recent shots show soon.
                        for h in handles.reversed() {
                            if Task.isCancelled { return }
                            guard let info = PTPObjectInfo.parse(try await t.run(PTPOp.getObjectInfo, [h])) else { continue }
                            if info.isFolder {
                                subfolders.append((h, info.filename))
                            } else if CapturedFileKind.classify(name: info.filename, format: info.format) != .other {
                                found.append(Entry(id: "ptp:\(storage):\(h)", source: .ptp(handle: h),
                                                   name: info.filename, size: Int64(info.size), date: info.captureDate))
                                publish()
                            }
                        }
                        // Sorted so the highest-numbered folder (100CANON < 101CANON) is read first.
                        folders.append(contentsOf: subfolders.sorted { $0.1 < $1.1 })
                    }
                }
                publish(true)
            } catch {
                publish(true)
                self?.message = usb ? tr("Đọc thẻ bị gián đoạn: %@", "\(error.localizedDescription)")
                                    : tr("Đọc thẻ qua Wi-Fi bị gián đoạn: %@", "\(error.localizedDescription)")
            }
            DebugLog.note("Card over \(tag): \(found.count) files listed")
            self?.listing = nil
            self?.listTask = nil
        }
    }

    /// GetObjectInfoEx gives the camera clock as raw seconds; GetObjectInfo gives a date string.
    /// Reading one file both ways gives the offset (rounded to 15 minutes) that makes them agree.
    private static func clockOffset(_ t: PTPTransport, probe: CanonFolderEntry?) async -> TimeInterval? {
        guard let probe, probe.time > 0,
              let data = try? await t.run(PTPOp.getObjectInfo, [probe.handle]),
              let date = PTPObjectInfo.parse(data)?.captureDate else { return nil }
        let raw = date.timeIntervalSince1970 - TimeInterval(probe.time)
        let rounded = (raw / 900).rounded() * 900
        return abs(rounded) <= 14 * 3600 ? rounded : nil
    }

    // MARK: Thumbnails

    func loadThumbnail(_ entry: Entry) {
        guard thumbnails[entry.id] == nil else { return }
        switch entry.source {
        case .usb(let file):
            file.requestThumbnailData(options: nil) { [weak self] data, error in
                Task { @MainActor in
                    if let data, let image = UIImage(data: data) {
                        self?.thumbnails[entry.id] = image
                    } else {
                        // ImageCaptureCore gives no thumbnail for the RP's MP4 files: ask the camera
                        // for the one it keeps (PTP GetThumb), as over Wi-Fi.
                        if let error { DebugLog.note("Thumb \(entry.name) via ImageCaptureCore failed: \(error.localizedDescription)") }
                        await self?.usbPTPThumb(entry, handle: file.ptpObjectHandle)
                    }
                }
            }
        case .ptp:
            if let cached = ThumbCache.read(entry) {
                thumbnails[entry.id] = cached
                return
            }
            thumbQueue.removeAll { $0.id == entry.id }
            thumbQueue.append(entry)
            startThumbWorker()
        }
    }

    /// One thumbnail at a time over Wi-Fi, the most recently requested first (what is on screen).
    private func startThumbWorker() {
        guard thumbTask == nil, let t = link else { return }
        thumbTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let entry = self.thumbQueue.popLast() else { break }
                guard self.thumbnails[entry.id] == nil, case .ptp(let h) = entry.source else { continue }
                if let data = try? await t.run(PTPOp.getThumb, [h]), let image = UIImage(data: data) {
                    self.thumbnails[entry.id] = image
                    ThumbCache.write(entry, data: data)
                }
            }
            self?.thumbTask = nil
        }
    }

    private func usbPTPThumb(_ entry: Entry, handle: UInt32) async {
        guard thumbnails[entry.id] == nil else { return }
        if let cached = ThumbCache.read(entry) { thumbnails[entry.id] = cached; return }
        guard let ptp = usbPTP, handle != 0 else { return }
        if let data = try? await ptp.run(PTPOp.getThumb, [handle]), let image = UIImage(data: data) {
            thumbnails[entry.id] = image
            ThumbCache.write(entry, data: data)
        } else {
            DebugLog.note("Thumb \(entry.name) via PTP failed")
        }
    }

    // MARK: Previews

    func loadPreview(_ entry: Entry) {
        guard previews[entry.id] == nil, entry.kind != .video, !previewLoading.contains(entry.id) else { return }
        loadThumbnail(entry)
        switch entry.source {
        case .usb(let file):
            let options: [ICCameraItemThumbnailOption: Any] = [.imageSourceThumbnailMaxPixelSize: 2048]
            file.requestThumbnailData(options: options) { [weak self] data, error in
                Task { @MainActor in
                    if let data, let image = UIImage(data: data) {
                        self?.previews[entry.id] = image
                    } else if let error {
                        DebugLog.note("Preview \(entry.name) failed: \(error.localizedDescription)")
                    }
                }
            }
        case .ptp(let h):
            guard let t = link else { return }
            previewLoading.insert(entry.id)
            Task { [weak self] in
                let started = Date()
                TransferActivity.active += 1
                defer { TransferActivity.active -= 1 }
                var jpeg: Data?
                if entry.kind == .raw {
                    // A CR3 carries a 1620x1080 JPEG preview near its start: read only that part.
                    if let head = await Self.readHead(t, handle: h, bytes: 1_500_000) {
                        jpeg = EmbeddedJPEG.largest(in: head, minimumBytes: 50_000)
                    }
                }
                if jpeg == nil, let data = try? await t.run(PTPOp.getObject, [h]) {
                    jpeg = entry.kind == .raw ? EmbeddedJPEG.largest(in: data, minimumBytes: 50_000) : data
                    self?.keepOriginal(entry.id, data)
                }
                guard let self else { return }
                self.previewLoading.remove(entry.id)
                guard let jpeg else { return }
                let image = await Task.detached(priority: .userInitiated) { Self.downsample(jpeg, maxPixel: 2048) }.value
                if let image { self.previews[entry.id] = UIImage(cgImage: image) }
                DebugLog.note("Preview \(entry.name) over Wi-Fi in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
            }
        }
    }

    /// Shooting details for the info panel: from the file already read for the preview, or
    /// from the first 512 KB of the file (EXIF sits at the start of JPEG and CR3 files).
    func metadata(_ entry: Entry) async -> PhotoMeta {
        var data = originals.first { $0.id == entry.id }?.data
        if data == nil, case .ptp(let h) = entry.source, let t = link {
            data = await Self.readHead(t, handle: h, bytes: 524_288)
        }
        if let data {
            let meta = PhotoMeta.read(data: data, name: entry.name, size: entry.size, fallbackDate: entry.date)
            if meta.groups.count > 1 { return meta }
        }
        return PhotoMeta(source: nil, fileName: entry.name, fileSize: entry.size, fallbackDate: entry.date)
    }

    private var exifLines: [String: String] = [:]

    /// ISO, shutter, aperture line for the viewer, read once per file.
    func exifLine(_ entry: Entry) async -> String? {
        if let l = exifLines[entry.id] { return l }
        let line = await metadata(entry).summary
        guard !line.isEmpty else { return nil }
        exifLines[entry.id] = line
        return line
    }

    /// Keeps memory in check when the viewer moves on.
    func dropPreviews(except keep: Set<String>) {
        previews = previews.filter { keep.contains($0.key) }
    }

    private func keepOriginal(_ id: String, _ data: Data) {
        originals.removeAll { $0.id == id }
        originals.append((id, data))
        if originals.count > 2 { originals.removeFirst() }
    }

    /// First `bytes` of a file. Canon's GetPartialObject (0x9107), then the standard one (0x101B).
    private static func readHead(_ t: PTPTransport, handle: UInt32, bytes: UInt32) async -> Data? {
        for code in [CanonOp.getPartialObject, UInt16(0x101B)] {
            if let r = try? await t.execute(PTPOperation(code, [handle, 0, bytes]), sending: nil),
               r.response.isOK, !r.data.isEmpty {
                return r.data
            }
        }
        return nil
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

    // MARK: Delete

    @Published private(set) var deleting = false

    /// Deletes files from the memory card, one at a time. The UI asks the user first; this cannot
    /// be undone. USB goes through ImageCaptureCore (which keeps its catalog right); Wi-Fi sends
    /// Canon's DeleteObject (0x9105), then the standard one (0x100B) if the camera refuses it.
    /// Protected files (0x200F) are kept and counted.
    @discardableResult
    func delete(_ ids: Set<String>) async -> (deleted: Int, failed: Int) {
        let doomed = entries.filter { ids.contains($0.id) }
        guard !doomed.isEmpty, !deleting else { return (0, 0) }
        deleting = true
        defer { deleting = false }
        var deleted: Set<String> = []
        var protected = 0
        var failed = 0
        let usbFiles = doomed.compactMap { e -> ICCameraFile? in if case .usb(let f) = e.source { return f } else { return nil } }
        if !usbFiles.isEmpty, let camera {
            camera.requestDeleteFiles(usbFiles)
            doomed.filter { if case .usb = $0.source { return true } else { return false } }.forEach { deleted.insert($0.id) }
        }
        if let t = link {
            for e in doomed {
                guard case .ptp(let h) = e.source else { continue }
                var ok = false
                var code: UInt16 = 0
                for (op, params) in [(CanonOp.deleteObject, [h]), (UInt16(0x100B), [h, 0])] {
                    guard let r = try? await t.execute(PTPOperation(op, params), sending: nil) else { break }
                    code = r.response.code
                    if r.response.isOK { ok = true; break }
                    if code == 0x200F { break } // write protected: the other command will not help
                }
                if ok { deleted.insert(e.id) } else if code == 0x200F { protected += 1 } else { failed += 1 }
            }
        }
        entries.removeAll { deleted.contains($0.id) }
        selected.subtract(deleted)
        deleted.forEach { thumbnails[$0] = nil; previews[$0] = nil }
        DebugLog.note("Card delete: \(deleted.count) deleted, \(protected) protected, \(failed) failed")
        var parts = [tr("Đã xoá %@ tệp khỏi thẻ.", "\(deleted.count)")]
        if protected > 0 { parts.append(tr("%@ tệp đang được khoá bảo vệ trên máy ảnh nên không xoá.", "\(protected)")) }
        if failed > 0 { parts.append(tr("%@ tệp máy ảnh không cho xoá.", "\(failed)")) }
        message = parts.joined(separator: " ")
        return (deleted.count, protected + failed)
    }

    // MARK: Import

    /// Downloads the selected files one after another (the camera handles one transfer at a time
    /// best), JPEGs before RAWs, and hands each finished file to `completion`.
    /// With `small`, each photo is saved at the size chosen in Settings instead of the original.
    func importSelected(small: Bool = false, completion: @escaping (URL) async -> Void) {
        let queue = entries.filter { selected.contains($0.id) }.sorted { $0.kind < $1.kind }
        guard !queue.isEmpty, importTask == nil else { return }
        progress = (0, queue.count)
        message = nil
        importTask = Task { [weak self] in
            var failures = 0
            for (i, entry) in queue.enumerated() {
                if Task.isCancelled { break }
                guard let self else { return }
                if let url = await self.downloadAsync(entry, small: small) {
                    await completion(url)
                    self.remember(entry)
                    self.selected.remove(entry.id)
                } else {
                    failures += 1
                }
                self.progress = (i + 1, queue.count)
            }
            guard let self else { return }
            self.message = failures == 0
                ? tr("Đã nhập %@ tệp.", "\(queue.count)")
                : tr("Đã nhập %@ tệp, %@ tệp lỗi.", "\(queue.count - failures)", "\(failures)")
            self.progress = nil
            self.importTask = nil
        }
    }

    func cancelImport() {
        importTask?.cancel()
    }

    func download(_ entry: Entry, small: Bool = false, completion: @escaping (URL) async -> Void) {
        Task {
            if let url = await downloadAsync(entry, small: small) {
                await completion(url)
                remember(entry)
            }
        }
    }

    private func downloadAsync(_ entry: Entry, small: Bool) async -> URL? {
        downloading.insert(entry.id)
        defer { downloading.remove(entry.id) }
        let folder = CaptureCoordinator.folder
        let base = (entry.name as NSString).deletingPathExtension
        let size = SaveSize.current
        let small = small && size != .full
        let edge = size.longEdge ?? 0
        let smallURL = folder.appendingPathComponent("\(base)_\(size.rawValue)MP.jpg")
        switch entry.source {
        case .usb(let file):
            guard let url = await downloadUSB(file, name: entry.name) else { return nil }
            guard small, entry.kind != .video, let data = try? Data(contentsOf: url) else { return url }
            return await Self.writeSmall(from: data, to: smallURL, maxPixel: edge) ?? url
        case .ptp(let h):
            // USB: ImageCaptureCore downloads the same file faster and streams big videos to disk.
            if usbPTP != nil, let file = iccFile(named: entry.name, size: entry.size) {
                guard let url = await downloadUSB(file, name: entry.name) else { return nil }
                guard small, entry.kind != .video, let data = try? Data(contentsOf: url) else { return url }
                return await Self.writeSmall(from: data, to: smallURL, maxPixel: edge) ?? url
            }
            guard let t = link else { return nil }
            TransferActivity.active += 1
            defer { TransferActivity.active -= 1 }
            if small, entry.kind == .raw, let head = await Self.readHead(t, handle: h, bytes: 1_500_000),
               let preview = EmbeddedJPEG.largest(in: head, minimumBytes: 50_000) {
                // RAW: the embedded preview (about 1.7MP) is the quick small copy, no full download.
                return await Self.writeSmall(from: preview, to: smallURL, maxPixel: edge)
            }
            let data: Data
            if let cached = originals.first(where: { $0.id == entry.id })?.data {
                data = cached
            } else {
                do {
                    data = try await t.run(PTPOp.getObject, [h])
                } catch {
                    message = tr("Không tải được %@: %@", "\(entry.name)", "\(error.localizedDescription)")
                    return nil
                }
            }
            if small, entry.kind != .video {
                return await Self.writeSmall(from: data, to: smallURL, maxPixel: edge)
            }
            let url = folder.appendingPathComponent(entry.name)
            do {
                try data.write(to: url, options: .atomic)
                return url
            } catch {
                message = tr("Không lưu được %@: %@", "\(entry.name)", "\(error.localizedDescription)")
                return nil
            }
        }
    }

    /// The ImageCaptureCore item for a file listed by the PTP index, once its catalog has it.
    private func iccFile(named name: String, size: Int64) -> ICCameraFile? {
        (camera?.mediaFiles ?? []).lazy.compactMap { $0 as? ICCameraFile }
            .first { $0.name == name && $0.fileSize == size }
    }

    private func downloadUSB(_ file: ICCameraFile, name: String) async -> URL? {
        let options: [ICDownloadOption: Any] = [
            .downloadsDirectoryURL: CaptureCoordinator.folder,
            .overwrite: true,
        ]
        return await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
            _ = file.requestDownload(options: options) { [weak self] filename, error in
                Task { @MainActor in
                    if let error {
                        self?.message = tr("Không tải được %@: %@", "\(name)", "\(error.localizedDescription)")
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

    // MARK: Image helpers

    nonisolated static func downsample(_ data: Data, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                                     kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// Writes a smaller JPEG (long edge `maxPixel`), keeping the original's EXIF (date, camera, exposure).
    nonisolated static func writeSmall(from data: Data, to url: URL, maxPixel: Int) async -> URL? {
        guard let out = await smallJPEG(from: data, maxPixel: maxPixel), (try? out.write(to: url, options: .atomic)) != nil
        else { return nil }
        return url
    }

    /// A smaller JPEG in memory, with the original's EXIF. Never larger than the source.
    nonisolated static func smallJPEG(from data: Data, maxPixel: Int) async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            let out = NSMutableData()
            guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = downsample(data, maxPixel: maxPixel),
                  let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)
            else { return nil }
            var props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
            props[kCGImagePropertyOrientation] = 1 // the pixels are already turned upright
            props[kCGImagePropertyPixelWidth] = nil
            props[kCGImagePropertyPixelHeight] = nil
            props[kCGImageDestinationLossyCompressionQuality] = 0.9
            if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                props[kCGImagePropertyTIFFDictionary] = tiff
            }
            CGImageDestinationAddImage(dest, image, props as CFDictionary)
            return CGImageDestinationFinalize(dest) ? out as Data : nil
        }.value
    }
}

/// Thumbnails read over Wi-Fi, kept in the app's caches folder by file name and size.
enum ThumbCache {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("CardThumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func url(_ e: CardBrowser.Entry) -> URL {
        let safe = e.name.replacingOccurrences(of: "/", with: "_")
        return folder.appendingPathComponent("\(safe)-\(e.size).jpg")
    }

    static func read(_ e: CardBrowser.Entry) -> UIImage? {
        UIImage(contentsOfFile: url(e).path)
    }

    static func write(_ e: CardBrowser.Entry, data: Data) {
        try? data.write(to: url(e), options: .atomic)
    }
}

extension CardBrowser {
    func demoFill() {
        var list: [Entry] = []
        for i in 0..<14 {
            let ext: String = (i >= 3 && i % 4 == 0) ? "CR3" : "JPG"
            let number: Int = i < 3 ? 101 + i : 210 + i
            let ago: Double = i < 3 ? Double(100 - 2 * i) : Double(i) * 9000
            list.append(Entry(id: "d\(i)", source: .ptp(handle: UInt32(i)), name: "IMG_0\(number).\(ext)",
                              size: 5_000_000, date: Date().addingTimeInterval(-ago)))
        }
        entries = list
        let t = SampleScene.make(width: 240, height: 160).map { UIImage(cgImage: $0) }
        for e in entries { thumbnails[e.id] = t }
    }
}
