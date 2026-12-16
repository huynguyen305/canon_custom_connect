import SwiftUI
import CoreImage
import EOSCore
import UniformTypeIdentifiers

/// Browse the built-in looks by family, try them on a sample or the latest photo,
/// pick one for live view and the styled copy, and import .cube files.
struct StylesView: View {
    @EnvironmentObject var looks: LookStore
    @EnvironmentObject var captures: CaptureCoordinator
    @State private var family: String = ""
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                StylePreview(selection: looks.selection, sourceURL: latestPhotoURL)
                    .frame(height: 220)
                Text(looks.selection.name).font(.headline)
                Toggle("Tự lưu thêm bản đã áp style sau khi chụp", isOn: $looks.saveStyledCopy)
                    .font(.footnote).padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        familyChip("Của tôi (.cube)")
                        ForEach(looks.families, id: \.self) { familyChip($0) }
                    }
                    .padding(.horizontal)
                }

                List {
                    if family == "Của tôi (.cube)" {
                        ForEach(looks.imported) { lut in
                            row(name: lut.name, selection: .imported(lut))
                        }
                        Button("Nhập file .cube…") { importing = true }
                        if let importError { Text(importError).font(.caption).foregroundStyle(.orange) }
                    } else {
                        row(name: LookRecipe.neutral.name, selection: .builtIn(.neutral))
                        ForEach(looks.looks(in: family)) { look in
                            row(name: look.name, selection: .builtIn(look))
                        }
                    }
                }
                .listStyle(.plain)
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

    private func row(name: String, selection: LookStore.Selection) -> some View {
        Button {
            looks.selection = selection
        } label: {
            HStack {
                Text(name)
                Spacer()
                if looks.selection == selection { Image(systemName: "checkmark") }
            }
        }
    }
}

/// Renders the selected look on the latest JPEG, or on a built-in test chart when there is none.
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
