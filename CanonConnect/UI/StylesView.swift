import SwiftUI
import CoreImage
import EOSCore
import UniformTypeIdentifiers
import PhotosUI

/// Browse the built-in looks by family, try them on sample photos the user picked from their
/// library (or the latest shot), pick one for live view and the styled copy, and import .cube files.
struct StylesView: View {
    @EnvironmentObject var looks: LookStore
    @EnvironmentObject var captures: CaptureCoordinator
    @StateObject private var thumbs = StyleThumbnails()
    @State private var family: String = ""
    @State private var importing = false
    @State private var importError: String?
    @StateObject private var samples = SampleStore()
    @State private var pickerItem: PhotosPickerItem?
    @State private var useLatest = false
    /// Photos from the library to style and save as new copies.
    @State private var styleItems: [PhotosPickerItem] = []
    @AppStorage(PhotoEditor.modeKey) private var styleInPlace = false
    @State private var styleProgress: String?
    @State private var styleDone: String?
    @State private var split = false
    @State private var fullScreen = false
    @State private var showSamples = false
    @State private var showOptions = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var isLandscape: Bool { verticalSizeClass == .compact }

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 8)]

    var body: some View {
        NavigationStack {
            Group {
                if isLandscape { landscapeLayout } else { portraitLayout }
            }
            .navigationTitle(tr("Style màu (%@)", "\(looks.builtIn.count)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(isLandscape ? .hidden : .visible, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showOptions = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel(tr("Tuỳ chọn style"))
                }
            }
            .onAppear {
                if family.isEmpty { family = chipFamilies.first ?? "" }
                syncThumbBase()
            }
            .onChange(of: samples.activeID) { _ in syncThumbBase() }
            .onChange(of: useLatest) { _ in syncThumbBase() }
            .onChange(of: styleItems) { items in
                guard !items.isEmpty else { return }
                Task { await styleLibrary(items) }
            }
            .onChange(of: pickerItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        useLatest = false
                        _ = samples.add(imageData: data)
                    }
                    pickerItem = nil
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data, .data]) { result in
                do {
                    try looks.importCube(from: result.get())
                    importError = nil
                } catch {
                    importError = tr("Không đọc được file: %@", "\(error.localizedDescription)")
                }
            }
            .sheet(isPresented: $showSamples) {
                NavigationStack {
                    ScrollView { sampleRow.padding() }
                        .navigationTitle(tr("Ảnh mẫu"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button(tr("Xong")) { showSamples = false } }
                }
                .presentationDetents([.height(220)])
            }
            .sheet(isPresented: $showOptions) { optionsSheet }
            .fullScreenCover(isPresented: $fullScreen) {
                ZStack(alignment: .topLeading) {
                    Color.black.ignoresSafeArea()
                    ZoomableStage(selection: looks.selection, sourceURL: previewURL)
                        .ignoresSafeArea()
                    Button { fullScreen = false } label: {
                        Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(.black.opacity(0.5), in: Circle())
                    }
                    .padding()
                }
                .environmentObject(looks)
            }
        }
    }

    /// Portrait: picture on top, style picker underneath.
    private var portraitLayout: some View {
        VStack(spacing: 0) {
            // The big picture stays put while styles are tried below, like Lightroom's presets.
            StyleStage(selection: looks.selection, sourceURL: previewURL, split: $split)
                .frame(maxWidth: .infinity)
                .frame(height: stageHeight)
                .onTapGesture(count: 2) { fullScreen = true }
            stageBar
            familyChips
            styleStrip
            Spacer(minLength: 0)
        }
    }

    /// Landscape: the picture fills the left, the style picker is a column on the right.
    private var landscapeLayout: some View {
        HStack(spacing: 0) {
            StyleStage(selection: looks.selection, sourceURL: previewURL, split: $split)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onTapGesture(count: 2) { fullScreen = true }
            Divider()
            VStack(spacing: 0) {
                stageBar
                familyChips
                styleGrid
            }
            .frame(width: 316)
        }
    }

    private var familyChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                familyChip(tr("Của tôi (.cube)"))
                ForEach(chipFamilies, id: \.self) { familyChip($0) }
            }
            .padding(.horizontal)
        }
        .padding(.vertical, 6)
    }

    /// Tiles of the chosen family, shared by the portrait row and the landscape grid.
    @ViewBuilder
    private var tileItems: some View {
        if family == tr("Của tôi (.cube)") {
            ForEach(looks.imported) { lut in
                tile(name: lut.name, image: nil, selection: .imported(lut))
            }
            Button { importing = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "plus").font(.title2)
                    Text(tr("Nhập .cube")).font(.caption2)
                }
                .frame(width: 88, height: 88)
                .background(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])))
            }
            .buttonStyle(.plain)
        } else {
            tile(look: .neutral)
            ForEach(looks.looks(in: family).filter { $0.id != LookRecipe.neutral.id }) { tile(look: $0).id($0.id) }
        }
    }

    /// Landscape: a vertical grid of tiles, three to a row.
    private var styleGrid: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 10) {
                    tileItems
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
                if family == tr("Của tôi (.cube)"), let importError {
                    Text(importError).font(.caption).foregroundStyle(.orange).padding(.horizontal)
                }
            }
            .onAppear {
                if case .builtIn(let r) = looks.selection { proxy.scrollTo(r.id, anchor: .center) }
            }
        }
    }

    private var stageHeight: CGFloat {
        min(UIScreen.main.bounds.height * 0.46, UIScreen.main.bounds.width * 0.9)
    }

    /// Style name, compare and full-screen controls under the picture.
    private var stageBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text(tr(looks.selection.name)).font(.headline).lineLimit(1)
                Text(split ? tr("Kéo vạch để so trước và sau") : tr("Giữ ngón tay trên ảnh để xem ảnh gốc"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Button { showSamples = true } label: { Image(systemName: "photo.stack") }
                .accessibilityLabel(tr("Đổi ảnh mẫu"))
            Button { withAnimation { split.toggle() } } label: {
                Image(systemName: split ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
            }
            .accessibilityLabel(tr("So sánh trước sau"))
            Button { fullScreen = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .accessibilityLabel(tr("Xem toàn màn hình"))
        }
        .font(.title3)
        .padding(.horizontal)
        .padding(.top, 8)
    }

    /// Portrait: one row of style tiles, scrolled sideways so the picture stays in view.
    private var styleStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) { tileItems }
                        .padding(.horizontal)
                }
                .onAppear {
                    if case .builtIn(let r) = looks.selection { proxy.scrollTo(r.id, anchor: .center) }
                }
            }
            if family == tr("Của tôi (.cube)"), let importError {
                Text(importError).font(.caption).foregroundStyle(.orange).padding(.horizontal)
            }
        }
    }

    /// Settings that used to fill the tab: what to save after a shot, and styling library photos.
    private var optionsSheet: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(tr("Lưu"), selection: $looks.saveMode) {
                        ForEach(StyleSaveMode.allCases) { Text(tr($0.label)).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text(tr("Sau khi chụp, lưu vào Ảnh"))
                } footer: {
                    Text(saveModeHint)
                }
                Section {
                    Picker(tr("Cách lưu"), selection: $styleInPlace) {
                        Text(tr("Lưu ảnh mới")).tag(false)
                        Text(tr("Sửa ảnh gốc")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    PhotosPicker(selection: $styleItems, maxSelectionCount: 30, matching: .images, photoLibrary: .shared()) {
                        Label(tr("Áp %@ cho ảnh trong thư viện…", "\(tr(looks.selection.name))"), systemImage: "wand.and.stars")
                    }
                    .disabled(styleProgress != nil)
                    if let line = styleProgress ?? styleDone { Text(line).font(.caption) }
                } footer: {
                    Text(styleInPlace
                         ? tr("Tối đa 30 ảnh. Style được áp thẳng vào ảnh trong Ảnh, như khi sửa trong app Ảnh; iOS hỏi một lần trước khi cho sửa. Muốn lấy lại bản gốc: mở ảnh trong app Ảnh, Sửa, Hoàn nguyên.")
                         : tr("Tối đa 30 ảnh. App lưu thêm một bản JPEG đã áp style vào Ảnh, cùng ngày chụp với ảnh gốc; ảnh gốc giữ nguyên."))
                }
            }
            .navigationTitle(tr("Tuỳ chọn style"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Xong")) { showOptions = false } }
        }
        .presentationDetents([.medium, .large])
    }

    private func styleLibrary(_ items: [PhotosPickerItem]) async {
        let total = items.count
        styleProgress = tr("Đang đọc %@ ảnh…", "\(total)")
        guard await PhotoSaver.ensureAccess() else {
            styleProgress = nil
            styleItems = []
            return
        }
        if styleInPlace {
            let ids = items.compactMap(\.itemIdentifier)
            let name = tr(looks.selection.name)
            // A fresh copy of the style's filter for the background renders.
            let filter = looks.filter()
            var jobs: [PhotoEditor.Job] = []
            for id in ids {
                jobs.append(PhotoEditor.Job(assetID: id, label: looks.selection.name) { img in
                    guard let f = filter?.copy() as? CIFilter else { return nil }
                    f.setValue(img, forKey: kCIInputImageKey)
                    return f.outputImage
                })
            }
            do {
                let changed = try await PhotoEditor.applyInPlace(jobs) { i, n in
                    styleProgress = tr("Đang áp %@: %@/%@…", "\(name)", "\(i)", "\(n)")
                }
                captures.didEditInPlace(changed)
                styleDone = tr("Đã áp style %@ vào %@/%@ ảnh gốc.", "\(name)", "\(changed.count)", "\(total)")
            } catch {
                styleDone = tr("Chưa sửa ảnh gốc: %@", error.localizedDescription)
            }
            styleItems = []
            styleProgress = nil
            return
        }
        var datas: [Data] = []
        for item in items {
            if let d = try? await item.loadTransferable(type: Data.self) { datas.append(d) }
        }
        let name = tr(looks.selection.name)
        let saved = await captures.styleLibraryPhotos(datas) { i in
            styleProgress = tr("Đang áp %@: %@/%@…", "\(name)", "\(i)", "\(datas.count)")
        }
        styleItems = []
        styleProgress = nil
        styleDone = tr("Đã lưu %@/%@ ảnh áp style %@ vào Ảnh.", "\(saved)", "\(total)", "\(name)")
    }

    private var saveModeHint: String {
        switch looks.saveMode {
        case .originalOnly: return tr("Không tạo bản style. Style chỉ dùng để xem trước trên live view.")
        case .originalAndStyled: return tr("Lưu ảnh gốc từ máy và thêm một bản JPEG đã áp style.")
        case .styledOnly: return tr("Chỉ bản JPEG đã áp style vào Ảnh. JPEG gốc và RAW vẫn giữ trong tab Ảnh của app.")
        }
    }

    /// Picture used for the big preview and every tile.
    private var previewURL: URL? {
        useLatest ? latestPhotoURL : samples.active.url
    }

    private func syncThumbBase() {
        if useLatest, let url = latestPhotoURL {
            thumbs.setBase(url: url, key: "latest:" + url.lastPathComponent)
        } else {
            thumbs.setBase(url: samples.active.url, key: samples.active.id)
        }
    }

    /// Row of sample pictures: the generated scene, photos the user added, the latest shot, and +.
    private var sampleRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(samples.samples) { sample in
                        sampleChip(selected: !useLatest && samples.activeID == sample.id,
                                   url: sample.url, title: sample.isGenerated ? tr("Cảnh vẽ") : nil) {
                            useLatest = false
                            samples.activeID = sample.id
                        }
                        .contextMenu {
                            if !sample.isGenerated {
                                Button(role: .destructive) { samples.remove(sample) } label: {
                                    Label(tr("Bỏ ảnh mẫu này"), systemImage: "trash")
                                }
                            }
                        }
                    }
                    if let latest = latestPhotoURL {
                        sampleChip(selected: useLatest, url: latest, title: tr("Vừa chụp")) { useLatest = true }
                    }
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        VStack(spacing: 2) {
                            Image(systemName: "plus").font(.title3)
                            Text(tr("Chọn ảnh mẫu")).font(.system(size: 9))
                        }
                        .frame(width: 72, height: 54)
                        .background(RoundedRectangle(cornerRadius: 6).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])))
                    }
                }
                .padding(.vertical, 2)
            }
            Text(tr("Ảnh mẫu lấy từ thư viện Ảnh của anh, chỉ lưu trong app. Nhấn giữ một ảnh để bỏ."))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func sampleChip(selected: Bool, url: URL?, title: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack(alignment: .bottom) {
                SampleThumb(url: url)
                if let title {
                    Text(title).font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 4).background(.black.opacity(0.6))
                }
            }
            .frame(width: 72, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.accentColor : .clear, lineWidth: 3))
        }
        .buttonStyle(.plain)
    }

    private var latestPhotoURL: URL? {
        captures.items.first { $0.kind == .jpeg && !$0.isStyledCopy && $0.hasLocalFile }?.url
    }

    /// Style families as chips. The neutral look sits first in every family's row, so it has no chip.
    private var chipFamilies: [String] { looks.families.filter { $0 != LookRecipe.neutral.family } }

    private func familyChip(_ name: String) -> some View {
        Button(tr(name)) { family = name }
            .font(.caption)
            .foregroundStyle(family == name ? Color.white : Color.accentColor)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(family == name ? Color.accentColor : Color.white.opacity(0.1))
            .clipShape(Capsule())
    }

    private func tile(look: LookRecipe) -> some View {
        tile(name: tr(look.name), image: thumbs.images[look.id], selection: .builtIn(look))
            .onAppear { thumbs.request(look) }
    }

    private func tile(name: String, image: CGImage?, selection: LookStore.Selection) -> some View {
        let isOn = looks.selection == selection
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { looks.selection = selection }
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    Rectangle().fill(Color.white.opacity(0.06))
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else {
                        Image(systemName: "camera.filters").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 88, height: 88)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(isOn ? Color.accentColor : .clear, lineWidth: 3))
                Text(name).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
                    .frame(width: 88, height: 28, alignment: .top)
                    .foregroundStyle(isOn ? Color.accentColor : .primary)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Renders the selected look on the latest JPEG, or on the generated sample scene.
struct StylePreview: View {
    @EnvironmentObject var looks: LookStore
    let selection: LookStore.Selection
    let sourceURL: URL?
    @State private var image: CGImage?
    private static let context = CIContext()

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            }
        }
        .task(id: "\(selection.id)|\(sourceURL?.path ?? "scene")") { render() }
    }

    private func render() {
        let base: CIImage
        if let sourceURL, let cg = SampleStore.loadImage(sourceURL, maxPixel: 900) {
            base = CIImage(cgImage: cg)
        } else if let scene = SampleScene.make(width: 600, height: 400) {
            base = CIImage(cgImage: scene)
        } else {
            base = Self.testChart()
        }
        let out = looks.apply(base, selection: selection)
        image = Self.context.createCGImage(out, from: base.extent)
    }

    /// A small synthetic chart: a hue sweep on top, a gray ramp in the middle, skin-like tones below.
    static func testChart() -> CIImage {
        let w: CGFloat = 600, h: CGFloat = 400
        var layers: [CIImage] = []
        let colors: [CIColor] = [
            CIColor(red: 0.9, green: 0.2, blue: 0.2), CIColor(red: 0.95, green: 0.7, blue: 0.2),
            CIColor(red: 0.3, green: 0.75, blue: 0.3), CIColor(red: 0.2, green: 0.6, blue: 0.85),
            CIColor(red: 0.35, green: 0.3, blue: 0.8), CIColor(red: 0.8, green: 0.3, blue: 0.7),
        ]
        let cw = w / CGFloat(colors.count)
        for (i, c) in colors.enumerated() {
            layers.append(CIImage(color: c).cropped(to: CGRect(x: CGFloat(i) * cw, y: h * 2 / 3, width: cw, height: h / 3)))
        }
        let ramp = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: w, y: 0),
            "inputColor0": CIColor.black, "inputColor1": CIColor.white,
        ])!.outputImage!.cropped(to: CGRect(x: 0, y: h / 3, width: w, height: h / 3))
        layers.append(ramp)
        let skins: [CIColor] = [
            CIColor(red: 0.98, green: 0.84, blue: 0.74), CIColor(red: 0.87, green: 0.68, blue: 0.55),
            CIColor(red: 0.69, green: 0.49, blue: 0.37), CIColor(red: 0.45, green: 0.31, blue: 0.24),
        ]
        let sw = w / CGFloat(skins.count)
        for (i, c) in skins.enumerated() {
            layers.append(CIImage(color: c).cropped(to: CGRect(x: CGFloat(i) * sw, y: 0, width: sw, height: h / 3)))
        }
        return layers.dropFirst().reduce(layers[0]) { $1.composited(over: $0) }
    }
}

/// Small thumbnail of a sample file, or of the generated scene when `url` is nil.
private struct SampleThumb: View {
    let url: URL?
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
        }
        .task(id: url?.path ?? "scene") {
            if let url {
                image = await Task.detached { SampleStore.loadImage(url, maxPixel: 160) }.value
            } else {
                image = SampleScene.make(width: 144, height: 108)
            }
        }
    }
}

/// Large before/after picture for the Styles tab. Hold a finger on it to see the original;
/// in split mode a draggable line shows the original on the left and the style on the right.
struct StyleStage: View {
    @EnvironmentObject var looks: LookStore
    let selection: LookStore.Selection
    let sourceURL: URL?
    @Binding var split: Bool
    var maxPixel = 1400

    @State private var base: CIImage?
    @State private var original: CGImage?
    @State private var styled: CGImage?
    @State private var holding = false
    @State private var divider: CGFloat = 0.5
    private static let context = CIContext()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let styled {
                    Image(decorative: styled, scale: 1).resizable().scaledToFit()
                }
                if let original, holding || split {
                    Image(decorative: original, scale: 1).resizable().scaledToFit()
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: split && !holding ? geo.size.width * divider : geo.size.width)
                        }
                }
                if split && !holding {
                    Rectangle().fill(.white).frame(width: 2)
                        .position(x: geo.size.width * divider, y: geo.size.height / 2)
                    Circle().fill(.white).frame(width: 28, height: 28)
                        .overlay(Image(systemName: "arrow.left.and.right").font(.caption.bold()).foregroundStyle(.black))
                        .position(x: geo.size.width * divider, y: geo.size.height / 2)
                        .gesture(DragGesture().onChanged { g in
                            divider = max(0.02, min(0.98, g.location.x / geo.size.width))
                        })
                }
                VStack {
                    HStack {
                        if split && !holding { badge(tr("GỐC")) }
                        Spacer()
                        badge(holding ? tr("GỐC") : "STYLE")
                    }
                    Spacer()
                }
                .padding(8)
                if styled == nil { ProgressView().tint(.white) }
            }
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.12, maximumDistance: 30, pressing: { pressing in
                if !split { holding = pressing }
            }, perform: {})
        }
        .clipped()
        .task(id: sourceURL?.path ?? "scene") { await loadBase() }
        .task(id: "\(selection.id)|\(sourceURL?.path ?? "scene")|\(base == nil)") { renderStyled() }
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.black.opacity(0.55), in: Capsule())
    }

    private func loadBase() async {
        let url = sourceURL
        let size = maxPixel
        let cg: CGImage? = await Task.detached(priority: .userInitiated) {
            if let url { return SampleStore.loadImage(url, maxPixel: size) }
            return SampleScene.make(width: 900, height: 600)
        }.value
        if let cg {
            base = CIImage(cgImage: cg)
            original = cg
        } else {
            let chart = StylePreview.testChart()
            base = chart
            original = Self.context.createCGImage(chart, from: chart.extent)
        }
        renderStyled()
    }

    private func renderStyled() {
        guard let base else { return }
        let out = looks.apply(base, selection: selection)
        styled = Self.context.createCGImage(out, from: base.extent)
    }
}

/// Full-screen version of the stage with pinch to zoom; hold to see the original.
struct ZoomableStage: View {
    let selection: LookStore.Selection
    let sourceURL: URL?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var split = false

    var body: some View {
        VStack(spacing: 0) {
            StyleStage(selection: selection, sourceURL: sourceURL, split: $split, maxPixel: 2400)
                .scaleEffect(scale)
                .gesture(MagnificationGesture()
                    .onChanged { v in scale = max(1, min(5, lastScale * v)) }
                    .onEnded { _ in lastScale = scale })
                .onTapGesture(count: 2) { withAnimation { scale = 1; lastScale = 1 } }
            HStack {
                Text(tr(selection.name)).font(.headline).foregroundStyle(.white)
                Spacer()
                Button { withAnimation { split.toggle() } } label: {
                    Image(systemName: split ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                        .font(.title3).foregroundStyle(.white)
                }
            }
            .padding()
            .background(.black)
        }
    }
}
