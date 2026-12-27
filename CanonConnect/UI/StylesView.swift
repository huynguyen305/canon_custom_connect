import SwiftUI
import CoreImage
import EOSCore
import UniformTypeIdentifiers
import PhotosUI

/// Try styles on a sample photo, pick one for live view and the styled copy, set how strong it is,
/// keep favorites (they also show in the strip on the shooting screen), import .cube files.
struct StylesView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var looks: LookStore
    @EnvironmentObject var captures: CaptureCoordinator
    @ObservedObject private var theme = Theme.shared
    @StateObject private var thumbs = StyleThumbnails()
    @StateObject private var samples = SampleStore()
    @State private var pickerItem: PhotosPickerItem?
    @State private var useLatest = false
    /// Photos from the library to style and save as new copies.
    @State private var styleItems: [PhotosPickerItem] = []
    @AppStorage(PhotoEditor.modeKey) private var styleInPlace = false
    @State private var styleProgress: String?
    @State private var styleDone: String?
    @State private var split = true
    @State private var fullScreen = false
    @State private var showOptions = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        Group {
            if isLandscape {
                HStack(spacing: 0) {
                    stage.frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: 0) { header; pickerArea }.frame(width: 340)
                }
            } else {
                VStack(spacing: 0) {
                    header
                    stage.aspectRatio(3.0 / 2.0, contentMode: .fit)
                    pickerArea
                }
            }
        }
        .foregroundStyle(Palette.text)
        .background(Palette.ground.ignoresSafeArea())
        .toolbar(isLandscape ? .hidden : .visible, for: .tabBar)
        .onAppear { syncThumbBase() }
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
        .sheet(isPresented: $showOptions) { optionsSheet }
        .fullScreenCover(isPresented: $fullScreen) {
            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()
                ZoomableStage(selection: looks.selection, sourceURL: previewURL)
                Button(tr("Đóng")) { fullScreen = false }
                    .font(.body.weight(.semibold)).foregroundStyle(theme.accent)
                    .padding(.horizontal, 14).frame(height: 44)
                    .background(Palette.ground.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                    .padding()
            }
            .environmentObject(looks)
        }
    }

    private var stage: some View {
        StyleStage(selection: looks.selection, sourceURL: previewURL, split: $split)
            .onTapGesture(count: 2) { fullScreen = true }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(tr(looks.selection.name)).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.7)
            Button { looks.toggleFavorite(looks.selection) } label: {
                Image(systemName: looks.isFavorite(looks.selection) ? "heart.fill" : "heart")
                    .foregroundStyle(looks.isFavorite(looks.selection) ? theme.accent : Palette.text)
                    .frame(width: 44, height: 44)
            }
            .disabled(looks.selection.isNeutral)
            .opacity(looks.selection.isNeutral ? 0 : 1)
            .accessibilityLabel(tr("Yêu thích"))
            Spacer(minLength: 0)
            Button { withAnimation { split.toggle() } } label: {
                Image(systemName: split ? "rectangle.split.2x1.fill" : "rectangle.split.2x1").frame(width: 44, height: 44)
            }
            .accessibilityLabel(tr("So sánh trước sau"))
            Button(tr("Tuỳ chọn")) { showOptions = true }
                .font(.body.weight(.semibold)).foregroundStyle(theme.accent).frame(minHeight: 44)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    private var pickerArea: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(tr("Mức style")).font(.subheadline.weight(.medium))
                Slider(value: $looks.strength, in: 0...1).tint(theme.accent).accessibilityLabel(tr("Mức style"))
                Text("\(Int((looks.strength * 100).rounded()))")
                    .font(.system(size: 18, weight: .semibold).width(.condensed).monospacedDigit())
                    .frame(width: 34, alignment: .trailing)
            }
            .padding(.horizontal, 16).frame(height: 48)
            .disabled(looks.selection.isNeutral)
            .opacity(looks.selection.isNeutral ? 0.4 : 1)
            Toggle(tr("Hiện trên live view"), isOn: $model.previewLook)
                .font(.subheadline.weight(.medium)).tint(theme.accent)
                .padding(.horizontal, 16).frame(height: 44)
            ScrollView {
                LookPicker(selected: looks.selection, thumbs: thumbs) { looks.selection = $0 }
                    .padding(.vertical, 8)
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
                Section(tr("Ảnh mẫu")) { sampleRow }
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
        case .styledOnly: return tr("Chỉ bản JPEG đã áp style vào Ảnh. JPEG gốc và RAW vẫn giữ trong Thư viện của app.")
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
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? theme.accent : .clear, lineWidth: 3))
        }
        .buttonStyle(.plain)
    }

    private var latestPhotoURL: URL? {
        captures.items.first { $0.kind == .jpeg && !$0.isStyledCopy && $0.hasLocalFile }?.url
    }

}

/// Fallback picture when no sample can be drawn.
enum StylePreview {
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
        .task(id: "\(selection.id)|\(sourceURL?.path ?? "scene")|\(base == nil)|\(looks.strength)") { renderStyled() }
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

/// A style on the sample picture, with its name.
struct LookTile: View {
    let selection: LookStore.Selection
    let isOn: Bool
    var width: CGFloat?
    let height: CGFloat
    @ObservedObject var thumbs: StyleThumbnails
    let action: () -> Void
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Color.white.opacity(0.06)
                    .frame(width: width, height: height)
                    .overlay {
                        if case let .builtIn(look) = selection, let image = thumbs.images[look.id] {
                            Image(decorative: image, scale: 1).resizable().scaledToFill()
                        } else {
                            Image(systemName: "camera.filters").foregroundStyle(Palette.dim)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isOn ? theme.accent : .clear, lineWidth: 3))
                Text(selection.isNeutral ? tr("Ảnh gốc") : tr(selection.name)).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(isOn ? theme.accent : Palette.text)
                    .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .onAppear { request() }
        .onChange(of: thumbs.images.isEmpty) { empty in if empty { request() } }
        .accessibilityLabel(selection.isNeutral ? tr("Ảnh gốc") : tr(selection.name))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func request() { if case let .builtIn(look) = selection { thumbs.request(look) } }
}

/// Families as chips with a grid under them. Favorites and imported styles come first. Used by
/// the Styles tab and by the photo editor.
struct LookPicker: View {
    let selected: LookStore.Selection
    @ObservedObject var thumbs: StyleThumbnails
    let pick: (LookStore.Selection) -> Void
    @EnvironmentObject var looks: LookStore
    @AppStorage("style.family") private var family = Self.favorites
    @State private var importing = false
    @State private var problem: String?

    private static let favorites = "*favorites", mine = "*mine"

    private var chips: [String] { [Self.favorites, Self.mine] + looks.families.filter { $0 != LookRecipe.neutral.family } }

    private var shown: [LookStore.Selection] {
        let list: [LookStore.Selection]
        switch family {
        case Self.favorites: list = looks.favoriteLooks
        case Self.mine: list = looks.imported.map { .imported($0) }
        default: list = looks.looks(in: family).map { .builtIn($0) }
        }
        return [.builtIn(.neutral)] + list.filter { !$0.isNeutral }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(chips, id: \.self) { f in
                        ChoiceChip(title: title(f), isOn: family == f, height: 38) { family = f }
                    }
                }
                .padding(.horizontal, 16)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 12) {
                ForEach(shown, id: \.id) { s in
                    LookTile(selection: s, isOn: s.id == selected.id, height: 72, thumbs: thumbs) { pick(s) }
                        .contextMenu {
                            if !s.isNeutral {
                                Button { looks.toggleFavorite(s) } label: {
                                    Label(looks.isFavorite(s) ? tr("Bỏ khỏi yêu thích") : tr("Thêm vào yêu thích"),
                                          systemImage: looks.isFavorite(s) ? "heart.slash" : "heart")
                                }
                            }
                            if case let .imported(lut) = s {
                                Button(role: .destructive) { looks.removeImported(lut) } label: { Label(tr("Xoá style này"), systemImage: "trash") }
                            }
                        }
                }
            }
            .padding(.horizontal, 16)
            if family == Self.favorites, looks.favorites.isEmpty {
                Text(tr("Chọn một style rồi chạm hình trái tim để giữ ở đây và trên màn chụp.")).font(.footnote).foregroundStyle(Palette.dim)
                    .padding(.horizontal, 16)
            }
            if family == Self.mine {
                Button(tr("Nhập tệp .cube")) { importing = true }
                    .buttonStyle(MainButtonStyle(fill: Palette.panel, text: Palette.text)).padding(.horizontal, 16)
                if let problem { Text(problem).font(.footnote).foregroundStyle(Palette.danger).padding(.horizontal, 16) }
            }
        }
        // An empty Favorites is a poor place to start.
        .onAppear { if family == Self.favorites, looks.favorites.isEmpty, chips.count > 2 { family = chips[2] } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data, .data]) { result in
            do {
                try looks.importCube(from: result.get())
                problem = nil
                pick(looks.selection)
            } catch {
                problem = tr("Không đọc được file: %@", "\(error.localizedDescription)")
            }
        }
    }

    private func title(_ f: String) -> String {
        switch f {
        case Self.favorites: return tr("Yêu thích")
        case Self.mine: return tr("Của tôi")
        default: return tr(f)
        }
    }
}
