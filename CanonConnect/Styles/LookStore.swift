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
    @Published var selection: Selection = .builtIn(.neutral) {
        didSet { UserDefaults.standard.set(selection.id, forKey: "style.selection") }
    }
    /// How much of the style to blend in, 0...1. Applies to live view, styled copies and edits.
    @Published var strength: Double = UserDefaults.standard.object(forKey: "style.strength") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(strength, forKey: "style.strength") }
    }
    /// Ids of the styles marked with a heart, newest last.
    @Published private(set) var favorites: [String] = UserDefaults.standard.stringArray(forKey: "style.favorites") ?? [] {
        didSet { UserDefaults.standard.set(favorites, forKey: "style.favorites") }
    }

    init() {
        loadImported()
        if let id = UserDefaults.standard.string(forKey: "style.selection"), let s = find(id) { selection = s }
    }

    func find(_ id: String) -> Selection? {
        if let l = builtIn.first(where: { $0.id == id }) { return .builtIn(l) }
        return imported.first { "cube-\($0.id)" == id }.map { .imported($0) }
    }

    func isFavorite(_ s: Selection) -> Bool { favorites.contains(s.id) }

    func toggleFavorite(_ s: Selection) {
        if let i = favorites.firstIndex(of: s.id) { favorites.remove(at: i) } else { favorites.append(s.id) }
    }

    var favoriteLooks: [Selection] { favorites.compactMap(find) }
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
    func filter(for sel: Selection? = nil, strength amount: Double? = nil) -> CIFilter? {
        let s = sel ?? selection
        let k = min(1, max(0, amount ?? strength))
        if s.isNeutral || k < 0.005 { return nil }
        let (dim, full) = cubeData(for: s)
        let data = k > 0.995 ? full : blended(full, dimension: dim, id: s.id, strength: k)
        let f = CIFilter.colorCubeWithColorSpace()
        f.cubeDimension = Float(dim)
        f.cubeData = data
        f.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        return f
    }

    /// The style mixed with "no change" inside the table itself, so it costs nothing extra per
    /// picture. Only the latest mix is kept.
    private var mix: (key: String, data: Data)?
    private func blended(_ full: Data, dimension n: Int, id: String, strength k: Double) -> Data {
        let key = "\(id)|\(Int((k * 100).rounded()))"
        if let mix, mix.key == key { return mix.data }
        let w = Float(k), top = Float(max(1, n - 1))
        var v = full.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard v.count == n * n * n * 4 else { return full }
        var i = 0
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    v[i] = Float(r) / top + (v[i] - Float(r) / top) * w
                    v[i + 1] = Float(g) / top + (v[i + 1] - Float(g) / top) * w
                    v[i + 2] = Float(b) / top + (v[i + 2] - Float(b) / top) * w
                    i += 4
                }
            }
        }
        let data = v.withUnsafeBufferPointer { Data(buffer: $0) }
        mix = (key, data)
        return data
    }

    func apply(_ image: CIImage, selection sel: Selection? = nil, strength amount: Double? = nil) -> CIImage {
        guard let f = filter(for: sel, strength: amount) else { return image }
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
        let id = UUID().uuidString
        let item = ImportedLUT(id: id, name: name, lut: lut)
        // Kept in the app, so imported styles are still there next time.
        try? text.write(to: Self.cubeFolder.appendingPathComponent("\(id)~\(name.replacingOccurrences(of: "/", with: "-")).cube"),
                        atomically: true, encoding: .utf8)
        imported.append(item)
        selection = .imported(item)
    }

    private static var cubeFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Looks", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func loadImported() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.cubeFolder, includingPropertiesForKeys: nil)) ?? []
        for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where f.pathExtension == "cube" {
            let parts = f.deletingPathExtension().lastPathComponent.split(separator: "~", maxSplits: 1).map(String.init)
            guard parts.count == 2, let text = try? String(contentsOf: f, encoding: .utf8),
                  let lut = try? CubeLUTParser.parse(text) else { continue }
            imported.append(ImportedLUT(id: parts[0], name: parts[1], lut: lut))
        }
    }

    func removeImported(_ item: ImportedLUT) {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.cubeFolder, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.hasPrefix(item.id) { try? FileManager.default.removeItem(at: f) }
        favorites.removeAll { $0 == "cube-\(item.id)" }
        if selection == .imported(item) { selection = .builtIn(.neutral) }
        imported.removeAll { $0.id == item.id }
    }
}
