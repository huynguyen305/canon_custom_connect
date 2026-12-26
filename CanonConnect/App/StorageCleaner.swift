import Foundation

/// What the app keeps on the phone, and cleanup of what it can rebuild.
///
/// Never touched by cleanup: photos that live only in the app (not in Photos). Cleanup removes
/// caches only: copies of Photos files made for viewing or editing, card thumbnails, and
/// temporary files. Everything removed is read again from Photos or the card when needed.
@MainActor
enum StorageCleaner {
    static let autoKey = "autoCleanup"
    static let lastKey = "lastCleanup"

    struct Usage {
        var appOnly: Int64 = 0
        var photosCache: Int64 = 0
        var cardThumbs: Int64 = 0
        var temporary: Int64 = 0
        var caches: Int64 { photosCache + cardThumbs + temporary }
    }

    static var autoEnabled: Bool {
        UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true
    }

    static var lastCleanup: Date? { UserDefaults.standard.object(forKey: lastKey) as? Date }

    private static var folders: (app: URL, photos: URL, thumbs: URL, temp: URL) {
        (CaptureCoordinator.folder, CaptureCoordinator.cacheFolder, ThumbCache.folder, FileManager.default.temporaryDirectory)
    }

    static func usage() async -> Usage {
        let f = folders
        return await Task.detached(priority: .utility) {
            Usage(appOnly: size(of: f.app), photosCache: size(of: f.photos),
                  cardThumbs: size(of: f.thumbs), temporary: size(of: f.temp))
        }.value
    }

    /// Removes cache files older than `age` seconds (0 = all). Returns bytes freed.
    @discardableResult
    static func clearCaches(olderThan age: TimeInterval = 0) async -> Int64 {
        let f = folders
        let freed = await Task.detached(priority: .utility) {
            remove(in: f.photos, olderThan: age) + remove(in: f.thumbs, olderThan: age == 0 ? 0 : age * 4)
                + remove(in: f.temp, olderThan: age == 0 ? 0 : 86_400)
        }.value
        UserDefaults.standard.set(Date(), forKey: lastKey)
        DebugLog.note("Storage cleanup freed \(freed / 1_048_576) MB")
        return freed
    }

    /// Weekly: caches not used for a week go. Runs at launch when a week has passed.
    static func runWeeklyIfDue() {
        guard autoEnabled else { return }
        if let last = lastCleanup, Date().timeIntervalSince(last) < 7 * 86_400 { return }
        Task { await clearCaches(olderThan: 7 * 86_400) }
    }

    nonisolated private static func files(in dir: URL) -> [URL] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys) else { return [] }
        return e.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    nonisolated private static func size(of dir: URL) -> Int64 {
        files(in: dir).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    nonisolated private static func remove(in dir: URL, olderThan age: TimeInterval) -> Int64 {
        var freed: Int64 = 0
        let now = Date()
        for url in files(in: dir) {
            let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let modified = v?.contentModificationDate ?? .distantPast
            guard age == 0 || now.timeIntervalSince(modified) > age else { continue }
            if (try? FileManager.default.removeItem(at: url)) != nil { freed += Int64(v?.fileSize ?? 0) }
        }
        return freed
    }
}
