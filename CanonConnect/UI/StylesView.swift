import SwiftUI
import CoreImage
import EOSCore
import UniformTypeIdentifiers

/// Browse the built-in looks by family, try them on a sample or the latest photo,
/// pick one for live view and the styled copy, and import .cube files.
struct StylesView: View {
    @EnvironmentObject var looks: LookStore
    @EnvironmentObject var captures: CaptureCoordinator
    @StateObject private var thumbs = StyleThumbnails()
    @State private var family: String = ""
    @State private var importing = false
    @State private var importError: String?
    @State private var previewOnMine = false

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    StylePreview(selection: looks.selection, sourceURL: previewOnMine ? latestPhotoURL : nil)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    HStack {
                        Text(looks.selection.name).font(.headline)
                        Spacer()
                        Picker("Ảnh thử", selection: $previewOnMine) {
                            Text("Ảnh mẫu").tag(false)
                            Text("Ảnh của tôi").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                        .disabled(latestPhotoURL == nil)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sau khi chụp, lưu vào Ảnh:").font(.footnote)
                        Picker("Lưu", selection: $looks.saveMode) {
                            ForEach(StyleSaveMode.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text(saveModeHint).font(.caption2).foregroundStyle(.secondary)
                    }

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
            .onAppear { if family.isEmpty { family = looks.families.first ?? "" } }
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

    private var saveModeHint: String {
        switch looks.saveMode {
        case .originalOnly: return "Không tạo bản style. Style chỉ dùng để xem trước trên live view."
        case .originalAndStyled: return "Lưu ảnh gốc từ máy và thêm một bản JPEG đã áp style."
        case .styledOnly: return "Chỉ bản JPEG đã áp style vào Ảnh. JPEG gốc và RAW vẫn giữ trong tab Ảnh của app."
        }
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
        .task(id: "\(selection.id)|\(sourceURL?.path ?? "chart")") { render() }
    }

    private func render() {
        let base: CIImage
        if let sourceURL, let src = CIImage(contentsOf: sourceURL, options: [.applyOrientationProperty: true]) {
            let s = 600 / max(src.extent.width, src.extent.height)
            base = src.transformed(by: CGAffineTransform(scaleX: s, y: s))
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
