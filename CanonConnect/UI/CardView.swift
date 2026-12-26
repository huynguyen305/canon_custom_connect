import SwiftUI

/// Photos already on the memory card, over USB-C or Wi-Fi, grouped by shooting day like the Photos app.
/// Tap "Chọn" to pick photos one by one or a whole day, then import them in one go.
struct CardView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var card: CardBrowser
    @EnvironmentObject var captures: CaptureCoordinator
    @State private var selecting = false
    /// Days the user folded away. Folded days show only their header.
    /// Days the user opened. Only the newest day starts open, so the tab shows recent shots
    /// at once and loads no thumbnails for older days until they are opened.
    @State private var expanded: Set<String> = []
    @State private var seeded = false
    /// The photo open in the viewer. Opening a photo downloads nothing.
    @State private var viewing: CardBrowser.Entry?
    @State private var confirmDelete = false
    /// Import waiting for the user's choice about files imported before (true = smaller copies).
    @State private var pendingImport: Bool?

    @AppStorage(GridDensity.key) private var gridColumns = 4
    @State private var pinchStart: Int?
    private var columns: [GridItem] { GridDensity.columns(gridColumns) }

    var body: some View {
        NavigationStack {
            ScrollView {
                Picker(tr("Loại"), selection: $card.filter) {
                    ForEach(CardBrowser.Filter.allCases) { Text(tr($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if let n = card.listing {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(tr("Đang đọc thẻ qua Wi-Fi… %@ ảnh", "\(n)")).font(.caption)
                    }
                    .padding(.top, 8)
                } else if card.entries.isEmpty {
                    if model.session == nil {
                        VStack(spacing: 10) {
                            Image(systemName: "sdcard").font(.largeTitle).foregroundStyle(.secondary)
                            Text(tr("Chưa nối máy ảnh")).font(.headline)
                            Button { model.selectedTab = .connect } label: {
                                Label(tr("Mở Cài đặt"), systemImage: "cable.connector")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 60)
                    } else {
                        Text(tr("Thẻ chưa có ảnh nào, hoặc máy ảnh đang đọc thẻ."))
                            .font(.footnote).foregroundStyle(.secondary).padding(.top, 40)
                    }
                }
                if let message = card.message {
                    Text(message).font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                }

                LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionHeaders]) {
                    ForEach(card.days) { day in
                        Section {
                            if expanded.contains(day.id) {
                                LazyVGrid(columns: columns, spacing: 2) {
                                    ForEach(day.entries) { entry in cell(entry).dragSelectCell(entry.id) }
                                }
                            }
                        } header: {
                            header(day)
                        }
                    }
                }
                .dragSelect(enabled: selecting,
                            order: card.days.filter { expanded.contains($0.id) }.flatMap { $0.entries.map(\.id) },
                            selection: $card.selected)
                .simultaneousGesture(MagnificationGesture()
                    .onChanged { scale in
                        if pinchStart == nil { pinchStart = gridColumns }
                        let n = GridDensity.live(start: pinchStart ?? gridColumns, scale: scale)
                        if n != gridColumns { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { gridColumns = n } }
                    }
                    .onEnded { _ in pinchStart = nil })
                .padding(.bottom, 80)
            }
            .navigationTitle(tr("Ảnh trên thẻ"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { card.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .needsCamera(model.session != nil)
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    let allFolded = !card.days.isEmpty && card.days.allSatisfy { !expanded.contains($0.id) }
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expanded = allFolded ? Set(card.days.map(\.id)) : []
                        }
                    } label: {
                        Label(allFolded ? tr("Mở tất cả") : tr("Thu gọn"),
                              systemImage: allFolded ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                    }
                    .disabled(card.days.isEmpty)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(selecting ? tr("Xong") : tr("Chọn")) {
                        selecting.toggle()
                        if !selecting { card.selected = [] }
                    }
                    .disabled(card.entries.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) { importBar }
            .onAppear { model.prepareCard(); seedExpansion() }
            .onChange(of: model.session?.transport.displayName) { _ in model.prepareCard() }
            .onChange(of: card.days.first?.id) { _ in seedExpansion() }
            .onChange(of: card.entries.isEmpty) { empty in if empty { seeded = false; expanded = [] } }
            .fullScreenCover(item: $viewing) { entry in
                CardPhotoViewer(entries: card.days.flatMap(\.entries), startID: entry.id)
                    .environmentObject(card)
                    .environmentObject(captures)
            }
        }
    }

    private func seedExpansion() {
        guard !seeded, let first = card.days.first else { return }
        seeded = true
        expanded = [first.id]
    }

    private func header(_ day: CardBrowser.Day) -> some View {
        let folded = !expanded.contains(day.id)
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
                        Text(day.date.map { Self.dayFormatter.string(from: $0) } ?? tr("Không rõ ngày"))
                            .font(.headline)
                        Text(tr("%@ tệp", "\(day.entries.count)")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            if selecting {
                Button(card.isWholeDaySelected(day) ? tr("Bỏ chọn") : tr("Chọn cả ngày")) { card.toggleDay(day) }
                    .font(.subheadline)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func cell(_ entry: CardBrowser.Entry) -> some View {
        let isSelected = card.selected.contains(entry.id)
        return Button {
            if selecting {
                card.toggle(entry)
            } else {
                viewing = entry
            }
        } label: {
            Color.white.opacity(0.06)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let thumb = card.thumbnails[entry.id] {
                        Image(uiImage: thumb).resizable().scaledToFill()
                    } else if entry.kind == .video {
                        Image(systemName: "film").font(.title2).foregroundStyle(.secondary)
                    }
                }
                .clipped()
            .overlay(alignment: .bottomLeading) {
                Text(entry.kind == .raw ? "RAW" : entry.kind == .video ? "VIDEO" : "")
                    .font(.system(size: 9, weight: .bold))
                    .padding(2)
                    .background(entry.kind == .jpeg ? Color.clear : Color.black.opacity(0.6))
                    .padding(3)
            }
            .overlay(alignment: .bottomTrailing) {
                Group {
                    if card.downloading.contains(entry.id) {
                        ProgressView().scaleEffect(0.6)
                    } else if selecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Color.accentColor : Color.white)
                            .background(Circle().fill(isSelected ? Color.white : Color.black.opacity(0.3)))
                    } else if card.wasImported(entry) || captures.hasImported(name: entry.name, date: entry.date) {
                        Image(systemName: "checkmark.circle").foregroundStyle(.green)
                    }
                }
                .padding(4)
            }
            .overlay(isSelected ? Color.white.opacity(0.25) : Color.clear)
        }
        .buttonStyle(.plain)
        .onAppear { card.loadThumbnail(entry) }
    }

    @ViewBuilder
    private var importBar: some View {
        if let p = card.progress {
            HStack {
                ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
                Text("\(p.done)/\(p.total)").font(.caption.monospacedDigit())
                Button(tr("Dừng")) { card.cancelImport() }.font(.caption)
            }
            .padding()
            .background(.bar)
        } else if selecting {
            HStack {
                Text(tr("Đã chọn %@", "\(card.selected.count)")).font(.subheadline)
                Spacer()
                Button(role: .destructive) { confirmDelete = true } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(card.selected.isEmpty || card.deleting)
                .confirmationDialog(tr("Xoá %@ tệp khỏi thẻ nhớ?", "\(card.selected.count)"), isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button(tr("Xoá %@ tệp khỏi thẻ", "\(card.selected.count)"), role: .destructive) {
                        Task { await card.delete(card.selected) }
                    }
                    Button(tr("Huỷ"), role: .cancel) {}
                } message: {
                    Text(tr("Các tệp sẽ bị xoá trên thẻ nhớ của máy ảnh và không lấy lại được. Ảnh đã lưu vào điện thoại vẫn còn."))
                }
                Menu {
                    Button {
                        startImport(small: false)
                    } label: {
                        Label(tr("Nguyên bản"), systemImage: "photo")
                    }
                    if SaveSize.current != .full {
                        Button {
                            startImport(small: true)
                        } label: {
                            Label(tr("Bản %@ (nhẹ, nhanh hơn)", SaveSize.current.label), systemImage: "photo.badge.arrow.down")
                        }
                    }
                } label: {
                    Label(tr("Nhập"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(card.selected.isEmpty)
                .confirmationDialog(tr("%@ / %@ tệp đã nhập trước đây", "\(alreadyImported.count)", "\(card.selected.count)"),
                                    isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
                                    titleVisibility: .visible) {
                    let small = pendingImport ?? false
                    if alreadyImported.count < card.selected.count {
                        Button(tr("Bỏ qua tệp đã nhập (nhập %@ tệp mới)", "\(card.selected.count - alreadyImported.count)")) {
                            for e in alreadyImported { card.selected.remove(e.id) }
                            runImport(small: small)
                        }
                    }
                    Button(tr("Nhập lại tất cả")) { runImport(small: small) }
                    Button(tr("Huỷ"), role: .cancel) {}
                } message: {
                    Text(tr("Các tệp có dấu tích xanh đã có trên điện thoại hoặc đã nhập từ thẻ này. Nhập lại sẽ tạo thêm một bản trong Ảnh."))
                }
            }
            .padding()
            .background(.bar)
        }
    }

    /// Selected card files that were imported before (recorded, or already in the library).
    private var alreadyImported: [CardBrowser.Entry] {
        card.entries.filter { card.selected.contains($0.id) && (card.wasImported($0) || captures.hasImported(name: $0.name, date: $0.date)) }
    }

    private func startImport(small: Bool) {
        if alreadyImported.isEmpty { runImport(small: small) } else { pendingImport = small }
    }

    private func runImport(small: Bool) {
        pendingImport = nil
        card.importSelected(small: small) { url in await captures.importDownloaded(url: url) }
    }

    static var dayFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateFormat = L10n.language == .vi ? "EEEE, d MMMM yyyy" : "EEEE, MMMM d, yyyy"
        return f
    }
}

/// Full-screen viewer for photos on the card. Swipe between photos; nothing is saved to the
/// phone until the user taps the download button.
struct CardPhotoViewer: View {
    @EnvironmentObject var card: CardBrowser
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss

    let entries: [CardBrowser.Entry]
    @State private var current: String
    @State private var confirmDelete = false
    @State private var removed: Set<String> = []
    @State private var zoomed = false
    @State private var info: CardBrowser.Entry?
    @State private var exifLine: String?
    @AppStorage(ExifDisplay.viewerKey) private var showExif = true

    init(entries: [CardBrowser.Entry], startID: String) {
        self.entries = entries
        _current = State(initialValue: startID)
    }

    private var shown: [CardBrowser.Entry] { entries.filter { !removed.contains($0.id) } }
    private var entry: CardBrowser.Entry? { shown.first { $0.id == current } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PhotoPager(items: shown, selection: $current, locked: $zoomed) { e in
                page(e)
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

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(.black.opacity(0.5), in: Circle())
            }
            Spacer()
            if let entry {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(entry.name).font(.subheadline.weight(.semibold))
                    Text(details(entry)).font(.caption).foregroundStyle(.white.opacity(0.7))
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
        if let entry {
            let busy = card.downloading.contains(entry.id)
            let done = card.wasImported(entry) || captures.hasImported(name: entry.name, date: entry.date)
            HStack {
                if let i = shown.firstIndex(where: { $0.id == entry.id }) {
                    Text("\(i + 1)/\(shown.count)").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Button { info = entry } label: {
                    Image(systemName: "info.circle").foregroundStyle(.white)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(tr("Thông tin ảnh"))
                Button(role: .destructive) { confirmDelete = true } label: {
                    Image(systemName: "trash").foregroundStyle(.white)
                }
                .buttonStyle(.bordered)
                .disabled(busy || card.deleting)
                .confirmationDialog(tr("Xoá %@ khỏi thẻ nhớ?", "\(entry.name)"), isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button(tr("Xoá khỏi thẻ"), role: .destructive) { Task { await deleteCurrent(entry) } }
                    Button(tr("Huỷ"), role: .cancel) {}
                } message: {
                    Text(tr("Tệp sẽ bị xoá trên thẻ nhớ của máy ảnh và không lấy lại được."))
                }
                if busy {
                    ProgressView().tint(.white)
                } else {
                    if entry.kind != .video, SaveSize.current != .full {
                        Button {
                            card.download(entry, small: true) { url in await captures.importDownloaded(url: url) }
                        } label: {
                            Label(tr("Lưu %@", SaveSize.current.label), systemImage: "photo")
                        }
                        .buttonStyle(.bordered)
                        .tint(.white)
                    }
                    Button {
                        card.download(entry) { url in await captures.importDownloaded(url: url) }
                    } label: {
                        Label(done ? tr("Lưu lại nguyên bản") : tr("Lưu nguyên bản"),
                              systemImage: done ? "checkmark.circle" : "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
            .background(.black.opacity(0.5))
        }
    }

    private func details(_ e: CardBrowser.Entry) -> String {
        var parts: [String] = []
        if let d = e.date { parts.append(Self.time.string(from: d)) }
        parts.append(ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file))
        if e.kind == .raw { parts.append("RAW") }
        return parts.joined(separator: " · ")
    }

    /// Deletes the photo on screen and moves to the next one (or closes when none is left).
    private func deleteCurrent(_ e: CardBrowser.Entry) async {
        let list = shown
        let i = list.firstIndex(where: { $0.id == e.id }) ?? 0
        let result = await card.delete([e.id])
        guard result.deleted > 0 else { return }
        removed.insert(e.id)
        let rest = shown
        if rest.isEmpty { dismiss(); return }
        current = rest[min(i, rest.count - 1)].id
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
}
