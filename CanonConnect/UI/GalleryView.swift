import SwiftUI
import ImageIO
import EOSCore

/// Photos already on the phone (in the app's own library), laid out like the Card tab:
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

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 2)]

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
                Picker("Loại", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if captures.items.isEmpty {
                    Text("Ảnh chụp và ảnh tải từ thẻ sẽ hiện ở đây.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.top, 40)
                }

                LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionHeaders]) {
                    ForEach(days) { day in
                        Section {
                            if expanded.contains(day.id) {
                                LazyVGrid(columns: columns, spacing: 2) {
                                    ForEach(day.items) { cell($0) }
                                }
                            }
                        } header: {
                            header(day)
                        }
                    }
                }
                .padding(.bottom, 80)
            }
            .navigationTitle("Ảnh trên điện thoại")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    let allFolded = !days.isEmpty && days.allSatisfy { !expanded.contains($0.id) }
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expanded = allFolded ? Set(days.map(\.id)) : []
                        }
                    } label: {
                        Label(allFolded ? "Mở tất cả" : "Thu gọn",
                              systemImage: allFolded ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                    }
                    .disabled(days.isEmpty)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(selecting ? "Xong" : "Chọn") {
                        selecting.toggle()
                        if !selecting { selected = [] }
                    }
                    .disabled(captures.items.isEmpty)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Toggle("Tự lưu ảnh mới vào Ảnh", isOn: $captures.saveToPhotos)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { actionBar }
            .onAppear(perform: seed)
            .onChange(of: days.first?.id) { _ in seed() }
            .fullScreenCover(item: $viewing) { item in
                PhoneViewer(items: days.flatMap(\.items), startID: item.id)
                    .environmentObject(captures)
                    .environmentObject(looks)
            }
        }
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
                        Text(day.date.map { CardView.dayFormatter.string(from: $0) } ?? "Không rõ ngày")
                            .font(.headline)
                        Text("\(day.items.count) tệp").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            if selecting {
                Button(wholeDay ? "Bỏ chọn" : "Chọn cả ngày") {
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
            Thumbnail(url: item.url, kind: item.kind, styled: item.isStyledCopy)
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
                Text("Đã chọn \(chosen.count)").font(.subheadline)
                Spacer()
                ShareLink(items: chosen.map(\.url)) { Image(systemName: "square.and.arrow.up") }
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
                .disabled(chosen.isEmpty || saving)
                .accessibilityLabel("Lưu vào Ảnh")
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                    .disabled(chosen.isEmpty)
                    .confirmationDialog("Xoá \(chosen.count) tệp khỏi app?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Xoá \(chosen.count) tệp", role: .destructive) {
                            captures.deleteItems(selected)
                            selected = []
                        }
                        Button("Huỷ", role: .cancel) {}
                    } message: {
                        Text("Chỉ xoá trong app. Bản đã lưu vào Ảnh và ảnh trên thẻ nhớ vẫn còn.")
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

    init(items: [CapturedItem], startID: String) {
        self.items = items
        _current = State(initialValue: startID)
    }

    private var shown: [CapturedItem] { items.filter { !removed.contains($0.id) } }
    private var item: CapturedItem? { shown.first { $0.id == current } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $current) {
                ForEach(shown) { i in
                    LargeImage(url: i.url, kind: i.kind).tag(i.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) { topBar }
        .overlay(alignment: .bottom) { bottomBar }
        .statusBarHidden()
        .fullScreenCover(item: $editing) { i in
            NavigationStack {
                RAWEditView(editor: RAWEditor(url: i.url, looks: looks))
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) { Button("Đóng") { editing = nil } }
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
                    Text(item.url.lastPathComponent).font(.subheadline.weight(.semibold))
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
                    .confirmationDialog("Xoá \(item.url.lastPathComponent) khỏi app?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Xoá khỏi app", role: .destructive) { delete(item) }
                        Button("Huỷ", role: .cancel) {}
                    } message: {
                        Text("Bản đã lưu vào Ảnh và ảnh trên thẻ nhớ vẫn còn.")
                    }
                ShareLink(item: item.url) { Image(systemName: "square.and.arrow.up") }
                Button {
                    Task { _ = await captures.saveItemsToPhotos([item]) }
                } label: { Image(systemName: "photo.on.rectangle.angled") }
                    .accessibilityLabel("Lưu vào Ảnh")
                if item.kind == .raw {
                    Button { editing = item } label: { Label("Chỉnh RAW", systemImage: "slider.horizontal.3") }
                        .buttonStyle(.borderedProminent)
                }
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .padding()
            .background(.black.opacity(0.5))
        }
    }

    private func delete(_ item: CapturedItem) {
        let list = shown
        let i = list.firstIndex(where: { $0.id == item.id }) ?? 0
        captures.deleteItems([item.id])
        removed.insert(item.id)
        let rest = shown
        if rest.isEmpty { dismiss(); return }
        current = rest[min(i, rest.count - 1)].id
    }
}

/// A photo decoded at screen size (RAW shows its embedded preview), off the main thread.
private struct LargeImage: View {
    let url: URL
    let kind: CapturedFileKind
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if kind == .video {
                Label("Video: mở bằng nút chia sẻ", systemImage: "video")
                    .font(.footnote).foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            guard kind != .video else { return }
            image = await Thumbnail.load(url, maxPixel: 2400)
        }
    }
}

struct Thumbnail: View {
    let url: URL
    let kind: CapturedFileKind
    var styled = false
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Color.white.opacity(0.06))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if kind == .video {
                Image(systemName: "film").font(.title2).foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: 96)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            let tag = kind == .raw ? "RAW" : kind == .video ? "VIDEO" : styled ? "STYLE" : ""
            if !tag.isEmpty {
                Text(tag).font(.system(size: 9, weight: .bold)).padding(2)
                    .background(Color.black.opacity(0.6)).padding(3)
            }
        }
        .task(id: url) { image = await Self.load(url, maxPixel: 300) }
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
