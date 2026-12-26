import SwiftUI
import AVKit
import ImageIO
import UIKit
import EOSCore

/// Photos the app brought to the phone, laid out like the Card tab. Photos saved to the
/// iPhone's Photos library are read from there (the app keeps no second copy); only files
/// that are not in Photos live in the app. Laid out like the Card tab:
/// grouped by shooting day with only the newest day open, a filter, multi-select with
/// "whole day", and a full-screen viewer with swipe, share, save to Photos, RAW edit and delete.
struct GalleryView: View {
    @EnvironmentObject var captures: CaptureCoordinator
    @EnvironmentObject var looks: LookStore

    enum Filter: String, CaseIterable, Identifiable {
        case all = "Tất cả", jpeg = "JPEG", raw = "RAW", styled = "Style", video = "Video"
        var id: String { rawValue }
    }

    struct Day: Identifiable {
        let id: String
        let date: Date?
        let items: [CapturedItem]
    }

    @State private var filter: Filter = .all
    @State private var expanded: Set<String> = []
    @State private var seeded = false
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var viewing: CapturedItem?
    @State private var confirmDelete = false
    @State private var saving = false
    @State private var shareURLs: [URL] = []
    @State private var sharing = false
    @State private var cleaning = false
    @State private var cleanResult: String?

    @AppStorage(GridDensity.key) private var gridColumns = 4
    @State private var pinchStart: Int?
    private var columns: [GridItem] { GridDensity.columns(gridColumns) }
    @State private var converting: [CapturedItem]?
    @State private var comparing: [CapturedItem]?
    @State private var batchDenoise: [CapturedItem]?
    @State private var findingSimilar = false

    private var days: [Day] {
        let visible = captures.items.filter { item in
            switch filter {
            case .all: return true
            case .jpeg: return (item.kind == .jpeg || item.kind == .heif) && !item.isStyledCopy
            case .raw: return item.kind == .raw
            case .styled: return item.isStyledCopy
            case .video: return item.kind == .video
            }
        }
        return DayGrouping.group(visible) { $0.date }.map { g in
            Day(id: g.day.map { String($0.timeIntervalSince1970) } ?? "undated", date: g.day, items: g.items)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Picker(tr("Loại"), selection: $filter) {
                    ForEach(Filter.allCases) { Text(tr($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if captures.items.isEmpty {
                    Text(tr("Ảnh chụp và ảnh tải từ thẻ sẽ hiện ở đây."))
                        .font(.footnote).foregroundStyle(.secondary).padding(.top, 40)
                }

                LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionHeaders]) {
                    ForEach(days) { day in
                        Section {
                            if expanded.contains(day.id) {
                                LazyVGrid(columns: columns, spacing: 2) {
                                    ForEach(day.items) { cell($0).dragSelectCell($0.id) }
                                }
                            }
                        } header: {
                            header(day)
                        }
                    }
                }
                .dragSelect(enabled: selecting,
                            order: days.filter { expanded.contains($0.id) }.flatMap { $0.items.map(\.id) },
                            selection: $selected)
                .simultaneousGesture(MagnificationGesture()
                    .onChanged { scale in
                        if pinchStart == nil { pinchStart = gridColumns }
                        let n = GridDensity.live(start: pinchStart ?? gridColumns, scale: scale)
                        if n != gridColumns { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { gridColumns = n } }
                    }
                    .onEnded { _ in pinchStart = nil })
                .padding(.bottom, 80)
            }
            .navigationTitle(tr("Ảnh trên điện thoại"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    let allFolded = !days.isEmpty && days.allSatisfy { !expanded.contains($0.id) }
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expanded = allFolded ? Set(days.map(\.id)) : []
                        }
                    } label: {
                        Label(allFolded ? tr("Mở tất cả") : tr("Thu gọn"),
                              systemImage: allFolded ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                    }
                    .disabled(days.isEmpty)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(selecting ? tr("Xong") : tr("Chọn")) {
                        selecting.toggle()
                        if !selecting { selected = [] }
                    }
                    .disabled(captures.items.isEmpty)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Toggle(tr("Tự lưu ảnh mới vào Ảnh"), isOn: $captures.saveToPhotos)
                        Button { findingSimilar = true } label: {
                            Label(tr("Tìm ảnh giống nhau"), systemImage: "square.stack.3d.up")
                        }
                        Button {
                            cleaning = true
                            Task {
                                let r = await captures.removeDuplicateCopies()
                                cleaning = false
                                cleanResult = r.count == 0
                                    ? tr("Không có bản trùng. App đang dùng %@.", "\(Self.mb(captures.appStorageBytes))")
                                    : tr("Đã bỏ %@ bản trùng, giải phóng %@. App còn dùng %@.", "\(r.count)", "\(Self.mb(r.bytes))", "\(Self.mb(captures.appStorageBytes))")
                            }
                        } label: {
                            Label(tr("Dọn bản trùng với Ảnh"), systemImage: "square.on.square.dashed")
                        }
                        .disabled(cleaning)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { actionBar }
            .onAppear {
                captures.reloadFromDisk()
                seed()
            }
            .overlay {
                if cleaning {
                    ProgressView(tr("Đang so với Ảnh…"))
                        .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .alert(tr("Dọn bản trùng"), isPresented: Binding(get: { cleanResult != nil }, set: { if !$0 { cleanResult = nil } })) {
                Button("OK") { cleanResult = nil }
            } message: {
                Text(cleanResult ?? "")
            }
            .sheet(isPresented: $sharing) { ShareSheet(items: shareURLs) }
            .sheet(isPresented: Binding(get: { comparing != nil }, set: { if !$0 { comparing = nil } })) {
                CompareView(items: comparing ?? []).environmentObject(captures)
            }
            .sheet(isPresented: Binding(get: { batchDenoise != nil }, set: { if !$0 { batchDenoise = nil } })) {
                DenoiseBatchView(items: batchDenoise ?? []).environmentObject(captures)
            }
            .sheet(isPresented: $findingSimilar) {
                SimilarGroupsView(items: captures.items).environmentObject(captures)
            }
            .sheet(isPresented: Binding(get: { converting != nil }, set: { if !$0 { converting = nil } })) {
                RAWBatchView(items: converting ?? [])
                    .environmentObject(captures)
                    .environmentObject(looks)
            }
            .onChange(of: days.first?.id) { _ in seed() }
            .fullScreenCover(item: $viewing) { item in
                PhoneViewer(items: days.flatMap(\.items), startID: item.id)
                    .environmentObject(captures)
                    .environmentObject(looks)
            }
        }
    }

    static func mb(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func seed() {
        guard !seeded, let first = days.first else { return }
        seeded = true
        expanded = [first.id]
    }

    private func header(_ day: Day) -> some View {
        let folded = !expanded.contains(day.id)
        let ids = Set(day.items.map(\.id))
        let wholeDay = !ids.isEmpty && ids.isSubset(of: selected)
        return HStack {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if folded { expanded.insert(day.id) } else { expanded.remove(day.id) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(folded ? 0 : 90))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(day.date.map { CardView.dayFormatter.string(from: $0) } ?? tr("Không rõ ngày"))
                            .font(.headline)
                        Text(tr("%@ tệp", "\(day.items.count)")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            if selecting {
                Button(wholeDay ? tr("Bỏ chọn") : tr("Chọn cả ngày")) {
                    if wholeDay { selected.subtract(ids) } else { selected.formUnion(ids) }
                }
                .font(.caption)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func cell(_ item: CapturedItem) -> some View {
        let isSelected = selected.contains(item.id)
        return Button {
            if selecting {
                if isSelected { selected.remove(item.id) } else { selected.insert(item.id) }
            } else {
                viewing = item
            }
        } label: {
            Thumbnail(item: item)
                .overlay(alignment: .bottomTrailing) {
                    if selecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Color.accentColor : Color.white)
                            .background(Circle().fill(isSelected ? Color.white : Color.black.opacity(0.3)))
                            .padding(4)
                    }
                }
                .overlay(isSelected ? Color.white.opacity(0.25) : Color.clear)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var actionBar: some View {
        if selecting {
            let chosen = captures.items.filter { selected.contains($0.id) }
            HStack(spacing: 12) {
                Text(tr("Đã chọn %@", "\(chosen.count)")).font(.subheadline)
                Spacer()
                Button {
                    Task {
                        var urls: [URL] = []
                        for item in chosen { if let u = await captures.ensureLocal(item) { urls.append(u) } }
                        shareURLs = urls
                        sharing = !urls.isEmpty
                    }
                } label: { Image(systemName: "square.and.arrow.up") }
                    .disabled(chosen.isEmpty)
                Button {
                    saving = true
                    Task {
                        _ = await captures.saveItemsToPhotos(chosen)
                        saving = false
                    }
                } label: {
                    if saving { ProgressView() } else { Image(systemName: "photo.on.rectangle.angled") }
                }
                .disabled(chosen.allSatisfy(\.inPhotos) || saving)
                .accessibilityLabel(tr("Lưu vào Ảnh"))
                let photos = chosen.filter { $0.kind != .video }
                if photos.count >= 2 {
                    Button { comparing = photos } label: { Image(systemName: "rectangle.split.1x2") }
                        .accessibilityLabel(tr("So sánh"))
                }
                if !photos.isEmpty {
                    Button { batchDenoise = photos } label: { Image(systemName: "sparkles") }
                        .accessibilityLabel(tr("Khử nhiễu"))
                }
                let raws = chosen.filter { $0.kind == .raw }
                if !raws.isEmpty {
                    Button { converting = raws } label: { Image(systemName: "wand.and.stars") }
                        .accessibilityLabel(tr("Chuyển RAW"))
                }
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                    .disabled(chosen.isEmpty)
                    .confirmationDialog(tr("Xoá %@ tệp?", "\(chosen.count)"), isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button(tr("Xoá %@ tệp", "\(chosen.count)"), role: .destructive) {
                            let ids = selected
                            selected = []
                            Task { await captures.deleteItems(ids) }
                        }
                        Button(tr("Huỷ"), role: .cancel) {}
                    } message: {
                        Text(chosen.contains(where: \.inPhotos)
                             ? tr("Ảnh đã lưu trong Ảnh của iPhone sẽ bị xoá khỏi Ảnh (vào mục Đã xoá gần đây). Ảnh trên thẻ nhớ vẫn còn.")
                             : tr("Ảnh trên thẻ nhớ vẫn còn."))
                    }
            }
            .buttonStyle(.bordered)
            .padding()
            .background(.bar)
        }
    }
}

/// Full-screen viewer for the phone library: swipe between photos, share, save to Photos,
/// open RAW files in the editor, delete from the app.
struct PhoneViewer: View {
    @EnvironmentObject var captures: CaptureCoordinator
    @EnvironmentObject var looks: LookStore
    @Environment(\.dismiss) private var dismiss

    let items: [CapturedItem]
    @State private var current: String
    @State private var removed: Set<String> = []
    @State private var confirmDelete = false
    @State private var editing: CapturedItem?
    @State private var shareURL: URL?
    @State private var busy = false
    @State private var zoomed = false
    @State private var info: CapturedItem?
    @State private var denoising: (url: URL, iso: Int?, item: CapturedItem)?
    @State private var currentISO: Int?
    @State private var exifLine: String?
    @AppStorage(ExifDisplay.viewerKey) private var showExif = true

    init(items: [CapturedItem], startID: String) {
        self.items = items
        _current = State(initialValue: startID)
    }

    private var shown: [CapturedItem] { items.filter { !removed.contains($0.id) } }
    private var item: CapturedItem? { shown.first { $0.id == current } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PhotoPager(items: shown, selection: $current, locked: $zoomed) { i in
                LargeImage(item: i, zoomed: $zoomed) { dismiss() }
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) { topBar }
        .overlay(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                if showExif, let exifLine, !zoomed { ExifBadge(text: exifLine).padding(.horizontal) }
                bottomBar
            }
        }
        .statusBarHidden()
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
        .sheet(isPresented: Binding(get: { denoising != nil }, set: { if !$0 { denoising = nil } })) {
            if let d = denoising { DenoiseView(url: d.url, iso: d.iso, item: d.item).environmentObject(captures) }
        }
        .task(id: current) { await readISO() }
        .fullScreenCover(item: $editing) { i in
            NavigationStack {
                RAWEditView(editor: RAWEditor(url: i.url, looks: looks))
                    .environmentObject(captures)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) { Button(tr("Đóng")) { editing = nil } }
                    }
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(.black.opacity(0.5), in: Circle())
            }
            Spacer()
            if let item {
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 4) {
                        if item.inPhotos { Image(systemName: "photo.on.rectangle").font(.caption) }
                        Text(item.name).font(.subheadline.weight(.semibold))
                    }
                    Text(CardPhotoViewer.time.string(from: item.date)).font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding()
    }

    @ViewBuilder
    private var bottomBar: some View {
        if let item {
            HStack(spacing: 14) {
                if let i = shown.firstIndex(where: { $0.id == item.id }) {
                    Text("\(i + 1)/\(shown.count)").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                    .confirmationDialog(tr("Xoá %@?", "\(item.name)"), isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button(item.inPhotos ? tr("Xoá khỏi Ảnh của iPhone") : tr("Xoá khỏi app"), role: .destructive) { delete(item) }
                        Button(tr("Huỷ"), role: .cancel) {}
                    } message: {
                        Text(item.inPhotos ? tr("Ảnh vào mục Đã xoá gần đây của Ảnh. Ảnh trên thẻ nhớ vẫn còn.")
                                           : tr("Ảnh trên thẻ nhớ vẫn còn."))
                    }
                Button {
                    Task {
                        busy = true
                        shareURL = await captures.ensureLocal(item)
                        busy = false
                    }
                } label: { Image(systemName: "square.and.arrow.up") }
                    .disabled(busy)
                if !item.inPhotos {
                    Button {
                        Task { _ = await captures.saveItemsToPhotos([item]) }
                    } label: { Image(systemName: "photo.on.rectangle.angled") }
                        .accessibilityLabel(tr("Lưu vào Ảnh"))
                }
                Button { info = item } label: { Image(systemName: "info.circle") }
                    .accessibilityLabel(tr("Thông tin ảnh"))
                if item.kind != .raw, item.kind != .video {
                    Button {
                        Task {
                            busy = true
                            if let url = await captures.ensureLocal(item) { denoising = (url, PhotoMeta.iso(of: url), item) }
                            busy = false
                        }
                    } label: {
                        Label((currentISO ?? 0) >= 6400 ? tr("Khử nhiễu") : "", systemImage: "sparkles")
                    }
                    .tint((currentISO ?? 0) >= 6400 ? .yellow : .white)
                    .accessibilityLabel(tr("Khử nhiễu"))
                    .disabled(busy)
                }
                if item.kind == .raw {
                    Button {
                        Task {
                            busy = true
                            if await captures.ensureLocal(item) != nil { editing = item }
                            busy = false
                        }
                    } label: {
                        if busy {
                            ProgressView().tint(.black)
                        } else {
                            Label(tr("Chỉnh RAW"), systemImage: "slider.horizontal.3")
                                .foregroundStyle(.black)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    // The bar tints everything white; a filled button needs dark text on it.
                    .buttonStyle(.borderedProminent)
                    .tint(.white)
                    .disabled(busy)
                }
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .padding()
            .background(.black.opacity(0.5))
        }
    }

    /// ISO of the photo on screen, so the denoise button stands out above ISO 6400.
    private func readISO() async {
        currentISO = nil
        exifLine = nil
        if let item, item.kind != .video, showExif {
            exifLine = await captures.exifLine(for: item, fetch: true)
        }
        guard let item, item.kind == .jpeg || item.kind == .heif else { return }
        if item.hasLocalFile { currentISO = PhotoMeta.iso(of: item.url) }
    }

    private func delete(_ item: CapturedItem) {
        let list = shown
        let i = list.firstIndex(where: { $0.id == item.id }) ?? 0
        Task {
            await captures.deleteItems([item.id])
            // Photos may still hold it if the user cancelled iOS's confirmation.
            guard !captures.items.contains(where: { $0.id == item.id }) else { return }
            removed.insert(item.id)
            let rest = shown
            if rest.isEmpty { dismiss(); return }
            current = rest[min(i, rest.count - 1)].id
        }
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
            let tag = item.kind == .raw ? "RAW" : item.kind == .video ? "VIDEO" : item.isStyledCopy ? "STYLE" : ""
            if !tag.isEmpty {
                Text(tag).font(.system(size: 9, weight: .bold)).padding(2)
                    .background(Color.black.opacity(0.6)).padding(3)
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
