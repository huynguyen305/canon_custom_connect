import SwiftUI
import AVKit
import ImageIO
import UIKit
import EOSCore

/// Full-screen viewer for the phone library: swipe between photos, share, edit, see the shooting
/// info. Delete takes the photo away at once, with Undo; the question comes once, for all of
/// them, when the viewer closes.
struct PhoneViewer: View {
    @EnvironmentObject var captures: CaptureCoordinator
    @EnvironmentObject var looks: LookStore
    @Environment(\.dismiss) private var dismiss

    let items: [CapturedItem]
    @State private var current: String
    /// Order in which photos were removed, for Undo.
    @State private var removed: [String] = []
    @State private var editing: EditBatch?
    @State private var shareURL: URL?
    @State private var busy = false
    @State private var zoomed = false
    @State private var info: CapturedItem?
    @State private var exifLine: String?
    @AppStorage(ExifDisplay.viewerKey) private var showExif = true
    @ObservedObject private var theme = Theme.shared

    init(items: [CapturedItem], startID: String) {
        self.items = items
        _current = State(initialValue: startID)
    }

    private var shown: [CapturedItem] { items.filter { !captures.bin.contains($0.id) } }
    private var item: CapturedItem? { shown.first { $0.id == current } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PhotoPager(items: shown, selection: $current, locked: $zoomed) { i in
                LargeImage(item: i, zoomed: $zoomed) { dismiss() }
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) {
            if !zoomed {
                ToolBarRow(title: item?.name ?? "", subtitle: item.map { CardPhotoViewer.time.string(from: $0.date) },
                           leading: tr("Đóng"), onLeading: { dismiss() }) {
                    Text(position).font(.footnote.monospacedDigit()).foregroundStyle(Palette.dim)
                }
                .background(.black.opacity(0.45))
            }
        }
        .overlay(alignment: .bottom) { if !zoomed { bottom } }
        .statusBarHidden()
        .preferredColorScheme(.dark)
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL { ShareSheet(items: [shareURL]) }
        }
        .sheet(item: $info) { i in
            PhotoInfoView {
                let url = await captures.ensureLocal(i)
                var meta = url.map { PhotoMeta.read(url: $0, fallbackDate: i.date) }
                    ?? PhotoMeta(source: nil, fileName: i.name, fileSize: nil, fallbackDate: i.date)
                if meta.groups.isEmpty { meta = PhotoMeta(source: nil, fileName: i.name, fileSize: nil, fallbackDate: i.date) }
                let thumb = await Thumbnail.image(for: i, maxPixel: 600)
                return (meta, thumb?.cgImage.flatMap(Histogram.init))
            }
        }
        .fullScreenCover(item: $editing) { b in
            PhotoEditView(items: b.items).environmentObject(captures).environmentObject(looks)
        }
        .task(id: current) {
            exifLine = nil
            guard showExif, let item, item.kind != .video else { return }
            let line = await captures.exifLine(for: item, fetch: true)
            if current == item.id { exifLine = line }
        }
    }

    private var position: String {
        guard let i = shown.firstIndex(where: { $0.id == current }) else { return "" }
        return "\(i + 1)/\(shown.count)"
    }

    private var bottom: some View {
        VStack(spacing: 0) {
            if !removed.isEmpty {
                RemovedBar(count: removed.count) { undo() }.padding(.bottom, 10)
            }
            if let exifLine {
                Text(exifLine)
                    .font(.system(size: 19, weight: .semibold).width(.condensed).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(.black.opacity(0.45))
            }
            HStack(spacing: 0) {
                if let item {
                    NamedAction(title: tr("Chia sẻ"), icon: "square.and.arrow.up", disabled: busy) {
                        Task {
                            busy = true
                            shareURL = await captures.ensureLocal(item)
                            busy = false
                        }
                    }
                    if item.kind != .video {
                        NamedAction(title: tr("Sửa"), icon: "slider.horizontal.3", disabled: busy) { editing = EditBatch(items: [item]) }
                    }
                    if !item.inPhotos {
                        NamedAction(title: tr("Lưu vào Ảnh"), icon: "square.and.arrow.down") {
                            Task { _ = await captures.saveItemsToPhotos([item]) }
                        }
                    }
                    NamedAction(title: tr("Thông tin"), icon: "info.circle") { info = item }
                    NamedAction(title: tr("Xoá"), icon: "trash", color: Palette.danger) { remove(item) }
                }
            }
            .padding(.horizontal, 8).padding(.top, 6)
            .background(Palette.card.ignoresSafeArea(edges: .bottom))
        }
        .foregroundStyle(Palette.text)
    }

    private func remove(_ item: CapturedItem) {
        let list = shown
        let i = list.firstIndex(where: { $0.id == item.id }) ?? 0
        let next = i + 1 < list.count ? list[i + 1] : (i > 0 ? list[i - 1] : nil)
        captures.bin.insert(item.id)
        removed.append(item.id)
        if let next { current = next.id } else { dismiss() }
    }

    private func undo() {
        guard let id = removed.popLast() else { return }
        captures.bin.remove(id)
        current = id
    }
}

/// "2 photos to delete when you close", with Undo.
struct RemovedBar: View {
    let count: Int
    let undo: () -> Void
    @ObservedObject private var theme = Theme.shared
    var body: some View {
        HStack {
            Text(tr("%@ ảnh sẽ xoá khi đóng", "\(count)")).font(.subheadline)
            Spacer()
            Button(tr("Hoàn tác"), action: undo).font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
                .frame(minHeight: 44)
        }
        .foregroundStyle(Palette.text)
        .padding(.horizontal, 14)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
    }
}

/// A photo decoded at screen size (RAW shows its embedded preview), off the main thread.
/// Photos kept in the iPhone's library are read from Photos.
private struct LargeImage: View {
    let item: CapturedItem
    @Binding var zoomed: Bool
    var onDismiss: () -> Void
    @State private var image: UIImage?
    @State private var loaded = false
    @State private var openingVideo = false
    @EnvironmentObject var captures: CaptureCoordinator

    var body: some View {
        ZStack {
            if let image {
                ZoomablePhoto(image: image, zoomed: $zoomed, onDismiss: onDismiss)
            } else if !loaded {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if item.kind == .video {
                Button { play() } label: {
                    if openingVideo {
                        ProgressView().tint(.white).scaleEffect(1.6)
                    } else {
                        Image(systemName: "play.circle.fill").font(.system(size: 64)).foregroundStyle(.white.opacity(0.9))
                            .shadow(radius: 4)
                    }
                }
                .disabled(openingVideo)
                .accessibilityLabel(tr("Phát video"))
            }
        }
        .task(id: "\(item.id)-\(captures.editStamps[item.id] ?? 0)") {
            image = await Thumbnail.image(for: item, maxPixel: 2400)
            loaded = true
        }
    }

    /// Plays the video in iOS's own player (controls, AirPlay, picture in picture).
    private func play() {
        openingVideo = true
        Task {
            await NativeVideo.play(item)
            openingVideo = false
        }
    }
}

/// Opens a video in AVPlayerViewController, presented full screen like the Photos app.
@MainActor
enum NativeVideo {
    static func play(_ item: CapturedItem) async {
        let playerItem: AVPlayerItem?
        if item.hasLocalFile {
            playerItem = AVPlayerItem(url: item.url)
        } else if let id = item.assetID {
            playerItem = await PhotosLibrary.playerItem(id)
        } else {
            playerItem = nil
        }
        guard let playerItem else {
            DebugLog.note("Video: nothing to play for \(item.name)")
            return
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let player = AVPlayer(playerItem: playerItem)
        let vc = AVPlayerViewController()
        vc.player = player
        vc.allowsPictureInPicturePlayback = true
        vc.modalPresentationStyle = .fullScreen
        guard let top = topController() else { return }
        top.present(vc, animated: true) { player.play() }
    }

    private static func topController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first { $0.isKeyWindow } }
            .first
        var vc = window?.rootViewController
        while let next = vc?.presentedViewController { vc = next }
        return vc
    }
}

struct Thumbnail: View {
    let item: CapturedItem
    @State private var image: UIImage?
    @State private var exif: String?
    @AppStorage(ExifDisplay.thumbsKey) private var showExif = false
    @EnvironmentObject var captures: CaptureCoordinator

    var body: some View {
        Color.white.opacity(0.06)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if item.kind == .video {
                    Image(systemName: "film").font(.title2).foregroundStyle(.secondary)
                }
            }
            .clipped()
        .overlay(alignment: .bottomLeading) {
            if let tag {
                Text(tag).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Palette.ground.opacity(0.8), in: RoundedRectangle(cornerRadius: 4)).padding(4)
            }
        }
        .overlay(alignment: .topLeading) {
            if showExif, let exif {
                ExifBadge(text: exif.replacingOccurrences(of: "   ", with: " "), compact: true).padding(2)
            }
        }
        .task(id: "\(item.id)-\(captures.editStamps[item.id] ?? 0)") {
            image = await Self.image(for: item, maxPixel: 300)
            if showExif, item.kind != .video { exif = await captures.exifLine(for: item, fetch: false) }
        }
    }

    private var tag: String? {
        let kind: String? = item.kind == .raw ? "RAW" : item.kind == .video ? "Video" : item.isStyledCopy ? "Style" : nil
        guard !item.inPhotos else { return kind }
        return kind.map { "\($0), " + tr("chỉ trong app") } ?? tr("Chỉ trong app")
    }

    /// From the file when the app has it, otherwise from Photos.
    static func image(for item: CapturedItem, maxPixel: Int) async -> UIImage? {
        if item.kind != .video, item.hasLocalFile, let img = await load(item.url, maxPixel: maxPixel) { return img }
        if let id = item.assetID { return await PhotosLibrary.image(id, maxPixel: maxPixel) }
        return nil
    }

    static func load(_ url: URL, maxPixel: Int) async -> UIImage? {
        await Task.detached(priority: .utility) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }.value
    }

    static func loadThumb(_ url: URL) async -> UIImage? { await load(url, maxPixel: 300) }
}

/// System share sheet for files copied back from Photos.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
