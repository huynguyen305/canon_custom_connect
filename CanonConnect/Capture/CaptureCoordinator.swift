import Foundation
import CoreImage
import ImageIO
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
    @Published var lastMessage: String?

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
            lastMessage = String(format: "%@ về sau %.1f giây (%.1f MB)", name, secs, Double(data.count) / 1_048_576)

            if saveToPhotos {
                try await PhotoSaver.savePhoto(data: data, uti: PhotoSaver.uti(forFileName: name))
            }
            if ref.kind == .jpeg, looks.saveStyledCopy, !looks.selection.isNeutral {
                try await saveStyledCopy(of: data, baseName: (name as NSString).deletingPathExtension)
            }
        } catch {
            lastMessage = "Không tải được \(ref.name): \(error.localizedDescription)"
        }
    }

    private func saveStyledCopy(of jpeg: Data, baseName: String) async throws {
        guard let input = CIImage(data: jpeg, options: [.applyOrientationProperty: true]) else { return }
        let styled = looks.apply(input)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let out = ciContext.jpegRepresentation(of: styled, colorSpace: space,
                                                     options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92])
        else { return }
        let url = Self.folder.appendingPathComponent("\(baseName)_style.jpg")
        try out.write(to: url, options: .atomic)
        items.insert(CapturedItem(id: url.path, url: url, kind: .jpeg, date: Date()), at: 0)
        if saveToPhotos {
            try await PhotoSaver.savePhoto(data: out, uti: PhotoSaver.uti(forFileName: url.lastPathComponent))
        }
    }

    /// Adds a file downloaded from the card browser to the in-app library.
    func importDownloaded(url: URL) {
        let kind = CapturedFileKind.classify(name: url.lastPathComponent, format: nil)
        items.insert(CapturedItem(id: url.path, url: url, kind: kind, date: Date()), at: 0)
    }

    func reloadFromDisk() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        items = urls.compactMap { url in
            let kind = CapturedFileKind.classify(name: url.lastPathComponent, format: nil)
            guard kind != .other else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return CapturedItem(id: url.path, url: url, kind: kind, date: date)
        }
        .sorted { $0.date > $1.date }
    }
}
