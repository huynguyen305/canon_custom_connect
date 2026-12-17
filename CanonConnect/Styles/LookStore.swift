import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import EOSCore

/// Holds the built-in 540+ looks, looks imported from the user's own .cube files,
/// and the currently selected look. Builds CIColorCube filters on demand (cached).
@MainActor
final class LookStore: ObservableObject {
    struct ImportedLUT: Identifiable, Hashable {
        let id: String
        let name: String
        let lut: CubeLUTParser.LUT

        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
        func hash(into h: inout Hasher) { h.combine(id) }
    }

    enum Selection: Hashable {
        case builtIn(LookRecipe)
        case imported(ImportedLUT)

        var id: String {
            switch self {
            case let .builtIn(l): return l.id
            case let .imported(l): return "cube-\(l.id)"
            }
        }

        var name: String {
            switch self {
            case let .builtIn(l): return l.name
            case let .imported(l): return l.name
            }
        }

        var isNeutral: Bool {
            if case let .builtIn(l) = self { return l.id == LookRecipe.neutral.id }
            return false
        }
    }

    let builtIn: [LookRecipe] = LookLibrary.all()
    @Published private(set) var imported: [ImportedLUT] = []
    @Published var selection: Selection = .builtIn(.neutral)
    /// What to keep after a shot when a style is selected. Persisted.
    @Published var saveMode: StyleSaveMode = StyleSaveMode(rawValue: UserDefaults.standard.string(forKey: "style.saveMode") ?? "")
        ?? .originalAndStyled {
        didSet { UserDefaults.standard.set(saveMode.rawValue, forKey: "style.saveMode") }
    }

    private var cache: [String: Data] = [:]
    private static let dimension = 25

    var families: [String] {
        var seen: [String] = []
        for l in builtIn where !seen.contains(l.family) { seen.append(l.family) }
        return seen
    }

    func looks(in family: String) -> [LookRecipe] { builtIn.filter { $0.family == family } }

    /// Returns a ready filter for the selection, or nil for the neutral look.
    func filter(for sel: Selection? = nil) -> CIFilter? {
        let s = sel ?? selection
        if s.isNeutral { return nil }
        let (dim, data) = cubeData(for: s)
        let f = CIFilter.colorCubeWithColorSpace()
        f.cubeDimension = Float(dim)
        f.cubeData = data
        f.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        return f
    }

    func apply(_ image: CIImage, selection sel: Selection? = nil) -> CIImage {
        guard let f = filter(for: sel) else { return image }
        f.setValue(image, forKey: kCIInputImageKey)
        return f.outputImage ?? image
    }

    private func cubeData(for s: Selection) -> (Int, Data) {
        switch s {
        case let .builtIn(look):
            if let d = cache[look.id] { return (Self.dimension, d) }
            let floats = LUTBuilder.cube(for: look, dimension: Self.dimension)
            let d = floats.withUnsafeBufferPointer { Data(buffer: $0) }
            cache[look.id] = d
            return (Self.dimension, d)
        case let .imported(item):
            let d = item.lut.rgba.withUnsafeBufferPointer { Data(buffer: $0) }
            return (item.lut.dimension, d)
        }
    }

    func importCube(from url: URL) throws {
        let needsScope = url.startAccessingSecurityScopedResource()
        defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
        let text = try String(contentsOf: url, encoding: .utf8)
        let lut = try CubeLUTParser.parse(text)
        let name = lut.title ?? url.deletingPathExtension().lastPathComponent
        let item = ImportedLUT(id: UUID().uuidString, name: name, lut: lut)
        imported.append(item)
        selection = .imported(item)
    }
}
