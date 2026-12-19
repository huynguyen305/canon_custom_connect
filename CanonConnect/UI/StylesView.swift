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
    @State private var styleProgress: String?
    @State private var styleDone: String?

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    StylePreview(selection: looks.selection, sourceURL: previewURL)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    HStack {
                        Text(looks.selection.name).font(.headline)
                        Spacer()
                    }
                    sampleRow
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sau khi chụp, lưu vào Ảnh:").font(.footnote)
                        Picker("Lưu", selection: $looks.saveMode) {
                            ForEach(StyleSaveMode.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text(saveModeHint).font(.caption2).foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        PhotosPicker(selection: $styleItems, maxSelectionCount: 30, matching: .images) {
                            Label("Áp style này cho ảnh trong thư viện…", systemImage: "wand.and.stars")
                        }
                        .disabled(styleProgress != nil)
                        Text(styleProgress ?? styleDone ?? "Chọn tối đa 30 ảnh bất kỳ (máy ảnh khác, điện thoại, ảnh tải về). App lưu thêm một bản JPEG đã áp style vào Ảnh, cùng ngày chụp với ảnh gốc; ảnh gốc giữ nguyên.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            familyChip("Của tôi (.cube)")
                            ForEach(looks.families, id: \.self) { familyChip($0) }
                        }
                    }

                    if family == "Của tôi (.cube)" {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(looks.imported) { lut in
                                tile(name: lut.name, image: nil, selection: .imported(lut))
                            }
                        }
                        Button("Nhập file .cube…") { importing = true }
                        if let importError { Text(importError).font(.caption).foregroundStyle(.orange) }
                    } else {
                        LazyVGrid(columns: columns, spacing: 10) {
                            tile(look: .neutral)
                            ForEach(looks.looks(in: family)) { tile(look: $0) }
                        }
                    }
                }
                .padding(.horizontal)
            }
            .navigationTitle("Style màu (\(looks.builtIn.count))")
            .onAppear {
                if family.isEmpty { family = looks.families.first ?? "" }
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
                    importError = "Không đọc được file: \(error.localizedDescription)"
                }
            }
        }
    }

    private func styleLibrary(_ items: [PhotosPickerItem]) async {
        let total = items.count
        styleProgress = "Đang đọc \(total) ảnh…"
        guard await PhotoSaver.ensureAccess() else {
            styleProgress = nil
            styleItems = []
            return
        }
        var datas: [Data] = []
        for item in items {
            if let d = try? await item.loadTransferable(type: Data.self) { datas.append(d) }
        }
        let name = looks.selection.name
        let saved = await captures.styleLibraryPhotos(datas) { i in
            styleProgress = "Đang áp \(name): \(i)/\(datas.count)…"
        }
        styleItems = []
        styleProgress = nil
        styleDone = "Đã lưu \(saved)/\(total) ảnh áp style \(name) vào Ảnh."
    }

    private var saveModeHint: String {
        switch looks.saveMode {
        case .originalOnly: return "Không tạo bản style. Style chỉ dùng để xem trước trên live view."
        case .originalAndStyled: return "Lưu ảnh gốc từ máy và thêm một bản JPEG đã áp style."
        case .styledOnly: return "Chỉ bản JPEG đã áp style vào Ảnh. JPEG gốc và RAW vẫn giữ trong tab Ảnh của app."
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
                                   url: sample.url, title: sample.isGenerated ? "Cảnh vẽ" : nil) {
                            useLatest = false
                            samples.activeID = sample.id
                        }
                        .contextMenu {
                            if !sample.isGenerated {
                                Button(role: .destructive) { samples.remove(sample) } label: {
                                    Label("Bỏ ảnh mẫu này", systemImage: "trash")
                                }
                            }
                        }
                    }
                    if let latest = latestPhotoURL {
                        sampleChip(selected: useLatest, url: latest, title: "Vừa chụp") { useLatest = true }
                    }
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        VStack(spacing: 2) {
                            Image(systemName: "plus").font(.title3)
                            Text("Chọn ảnh mẫu").font(.system(size: 9))
                        }
                        .frame(width: 72, height: 54)
                        .background(RoundedRectangle(cornerRadius: 6).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])))
                    }
                }
                .padding(.vertical, 2)
            }
            Text("Ảnh mẫu lấy từ thư viện Ảnh của anh, chỉ lưu trong app. Nhấn giữ một ảnh để bỏ.")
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
        captures.items.first { $0.kind == .jpeg && !$0.isStyledCopy }?.url
    }

    private func familyChip(_ name: String) -> some View {
        Button(name) { family = name }
            .font(.caption)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(family == name ? Color.accentColor : Color.white.opacity(0.1))
            .clipShape(Capsule())
    }

    private func tile(look: LookRecipe) -> some View {
        tile(name: look.name, image: thumbs.images[look.id], selection: .builtIn(look))
            .onAppear { thumbs.request(look) }
    }

    private func tile(name: String, image: CGImage?, selection: LookStore.Selection) -> some View {
        let isOn = looks.selection == selection
        return Button {
            looks.selection = selection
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
                .frame(height: 70)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(isOn ? Color.accentColor : .clear, lineWidth: 3))
                Text(name).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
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
