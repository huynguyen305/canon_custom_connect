import SwiftUI

/// Full-screen viewer for photos on the card. Swipe between photos; nothing is saved to the
/// phone until the user taps the download button.
struct CardPhotoViewer: View {
    @EnvironmentObject var card: CardBrowser
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss

    let entries: [CardBrowser.Entry]
    @State private var current: String
    @State private var removed: [String] = []
    @State private var zoomed = false
    @State private var info: CardBrowser.Entry?
    @State private var exifLine: String?
    @AppStorage(ExifDisplay.viewerKey) private var showExif = true

    init(entries: [CardBrowser.Entry], startID: String) {
        self.entries = entries
        _current = State(initialValue: startID)
    }

    private var shown: [CardBrowser.Entry] { entries.filter { !card.bin.contains($0.id) } }
    private var entry: CardBrowser.Entry? { shown.first { $0.id == current } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PhotoPager(items: shown, selection: $current, locked: $zoomed) { e in
                page(e)
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) {
            if !zoomed {
                ToolBarRow(title: entry?.name ?? "", subtitle: entry.map(details), leading: tr("Đóng"), onLeading: { dismiss() }) {
                    Text(position).font(.footnote.monospacedDigit()).foregroundStyle(Palette.dim)
                }
                .background(.black.opacity(0.45))
            }
        }
        .overlay(alignment: .bottom) { if !zoomed { bottom } }
        .preferredColorScheme(.dark)
        .task(id: current) {
            exifLine = nil
            guard showExif, let e = entry, e.kind != .video else { return }
            let line = await card.exifLine(e)
            if current == e.id { exifLine = line }
        }
        .sheet(item: $info) { e in
            PhotoInfoView {
                let meta = await card.metadata(e)
                let hist = (card.previews[e.id] ?? card.thumbnails[e.id])?.cgImage.flatMap(Histogram.init)
                return (meta, hist)
            }
        }
        .onAppear { preload() }
        .onChange(of: current) { _ in preload() }
        .onDisappear { card.dropPreviews(except: []) }
        .statusBarHidden()
    }

    private func page(_ e: CardBrowser.Entry) -> some View {
        ZStack {
            if let image = card.previews[e.id] ?? card.thumbnails[e.id] {
                ZoomablePhoto(image: image, zoomed: $zoomed) { dismiss() }
            }
            if card.previews[e.id] == nil && e.kind != .video {
                ProgressView().tint(.white)
            }
            if e.kind == .video {
                Label(tr("Video: tải về để xem"), systemImage: "video")
                    .font(.footnote).foregroundStyle(.white)
                    .padding(8).background(.black.opacity(0.6), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            if showExif, let exifLine {
                Text(exifLine)
                    .font(.system(size: 19, weight: .semibold).width(.condensed).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(.black.opacity(0.45))
            }
            HStack(spacing: 0) {
                if let entry {
                    let busy = card.downloading.contains(entry.id)
                    let done = card.wasImported(entry) || captures.hasImported(name: entry.name, date: entry.date)
                    if busy {
                        ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 54)
                    } else {
                        NamedAction(title: done ? tr("Nhập lại") : tr("Nhập nguyên bản"), icon: done ? "checkmark.circle" : "square.and.arrow.down") {
                            card.download(entry) { url in await captures.importDownloaded(url: url) }
                        }
                        if entry.kind != .video, SaveSize.current != .full {
                            NamedAction(title: tr("Nhập %@", SaveSize.current.label), icon: "photo") {
                                card.download(entry, small: true) { url in await captures.importDownloaded(url: url) }
                            }
                        }
                    }
                    NamedAction(title: tr("Thông tin"), icon: "info.circle") { info = entry }
                    NamedAction(title: tr("Xoá"), icon: "trash", color: Palette.danger, disabled: busy || card.deleting) { remove(entry) }
                }
            }
            .padding(.horizontal, 8).padding(.top, 6)
            .background(Palette.card.ignoresSafeArea(edges: .bottom))
        }
        .foregroundStyle(Palette.text)
    }

    private func remove(_ e: CardBrowser.Entry) {
        let list = shown
        let i = list.firstIndex(where: { $0.id == e.id }) ?? 0
        let next = i + 1 < list.count ? list[i + 1] : (i > 0 ? list[i - 1] : nil)
        card.bin.insert(e.id)
        removed.append(e.id)
        if let next { current = next.id } else { dismiss() }
    }

    private func undo() {
        guard let id = removed.popLast() else { return }
        card.bin.remove(id)
        current = id
    }

    private func details(_ e: CardBrowser.Entry) -> String {
        var parts: [String] = []
        if let d = e.date { parts.append(Self.time.string(from: d)) }
        parts.append(ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file))
        if e.kind == .raw { parts.append("RAW") }
        return parts.joined(separator: " · ")
    }

    /// Loads the current photo and its neighbours, and frees the rest.
    private func preload() {
        let entries = shown
        guard let i = entries.firstIndex(where: { $0.id == current }) else { return }
        // Over Wi-Fi each preview of a JPEG is a full file transfer, so only the photo on screen.
        let span = card.isWiFi ? 0 : 1
        let near = entries[max(0, i - span)...min(entries.count - 1, i + span)]
        near.forEach { card.loadPreview($0) }
        card.dropPreviews(except: Set(near.map(\.id)))
    }

    static var time: DateFormatter {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateFormat = L10n.language == .vi ? "HH:mm, d/M/yyyy" : "HH:mm, MMM d, yyyy"
        return f
    }

    static var dayFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateFormat = L10n.language == .vi ? "EEEE, d MMMM yyyy" : "EEEE, MMMM d, yyyy"
        return f
    }
}
