import Foundation
import Vision
import CoreGraphics
import UIKit
import EOSCore

/// Groups near-identical photos (bursts, retakes) and suggests the best one of each group,
/// with Apple's on-device Vision models (no download, nothing leaves the phone):
/// - Similarity: an image "feature print" per photo; two photos are compared by the cosine
///   similarity of their prints. Only photos taken within a minute of each other are compared.
/// - Best photo: a score from sharpness (variance of the Laplacian, the usual focus measure),
///   lighting (see `lighting(gray:width:height:faces:)`) and, when there are faces, Vision's
///   face capture quality (it accounts for blur, pose, closed eyes and lighting).
enum SimilarGroups {
    static let thresholdKey = "similarThreshold"
    /// 0.2 (strict) ... 0.9 (loose).
    static let defaultThreshold = 0.5
    static let maxGap: TimeInterval = 60

    struct Scored: Identifiable {
        let item: CapturedItem
        var id: String { item.id }
        var sharpness: Double
        /// Lighting quality 0...1.
        var exposure: Double
        var face: Double?
        var score: Double = 0
    }

    struct Group: Identifiable {
        let id: String
        var members: [Scored]
        var best: Scored? { members.max { $0.score < $1.score } }
        var bestLight: Scored? { members.max { $0.exposure < $1.exposure } }
        var sharpest: Scored? { members.max { $0.sharpness < $1.sharpness } }
        var reason: String {
            guard let b = best else { return "" }
            if let f = b.face, f >= (members.compactMap(\.face).max() ?? 0) { return tr("Khuôn mặt rõ nhất") }
            if b.id == sharpest?.id { return tr("Nét nhất") }
            return tr("Ánh sáng đẹp nhất")
        }
        /// Short labels for a member: what it does best in this group.
        func badges(_ m: Scored) -> [String] {
            var out: [String] = []
            if m.id == best?.id { out.append(tr("Tốt nhất")) }
            if m.id == bestLight?.id { out.append(tr("Ánh sáng đẹp nhất")) }
            if m.id == sharpest?.id { out.append(tr("Nét nhất")) }
            return out
        }
    }

    /// Minimum cosine similarity for "near-identical", from the looseness setting.
    static func minSimilarity(_ looseness: Double) -> Float { Float(1 - 0.32 * looseness) }

    /// Groups photos. Each photo's feature print and quality are analysed once and kept in
    /// `SimilarIndex`, so later scans only analyse new photos, and deleted photos simply drop out.
    static func find(items: [CapturedItem], looseness: Double,
                     progress: @escaping (Int, Int) -> Void) async -> [Group] {
        // A RAW with a JPEG of the same name is the same shot: look at the JPEG only.
        let jpegBases = Set(items.filter { $0.kind == .jpeg || $0.kind == .heif }
            .map { ($0.name as NSString).deletingPathExtension.replacingOccurrences(of: "_style", with: "") })
        let photos = items.filter { item in
            switch item.kind {
            case .jpeg, .heif: return !item.isStyledCopy
            case .raw: return !jpegBases.contains((item.name as NSString).deletingPathExtension)
            default: return false
            }
        }.sorted { $0.date < $1.date }

        let index = SimilarIndex.shared
        await index.prune(keeping: Set(items.map(\.id)))
        let missing = await index.missing(photos.map(\.id))
        let todo = photos.filter { missing.contains($0.id) }
        DebugLog.note("Similar: \(photos.count) photos, \(todo.count) new to analyse")
        progress(0, todo.count)
        for (i, item) in todo.enumerated() {
            if Task.isCancelled { break }
            if let ui = await Thumbnail.image(for: item, maxPixel: 1024), let cg = ui.cgImage,
               let entry = await Task.detached(priority: .utility, operation: { analyse(cg) }).value {
                await index.set(item.id, entry, saveEvery: 25)
            }
            progress(i + 1, todo.count)
        }
        await index.save()

        let minSim = minSimilarity(looseness)
        var groups: [Group] = []
        var current: [Scored] = []
        var lastPrint: [Float]?
        var lastDate: Date?
        func close() {
            if current.count >= 2 { groups.append(Group(id: current[0].id, members: score(current))) }
            current = []
        }
        for item in photos {
            guard let e = await index.entry(item.id) else { continue }
            let print = e.floats
            let near: Bool
            if let lastPrint, let lastDate, item.date.timeIntervalSince(lastDate) <= maxGap {
                near = cosine(print, lastPrint) >= minSim
            } else {
                near = false
            }
            if !near { close() }
            current.append(Scored(item: item, sharpness: e.sharpness, exposure: e.exposure, face: e.face))
            lastPrint = print
            lastDate = item.date
        }
        close()
        return groups
    }

    private static func analyse(_ cg: CGImage) -> SimilarIndex.Entry? {
        guard let print = featurePrint(cg) else { return nil }
        let q = measure(cg)
        return SimilarIndex.Entry(print: print.withUnsafeBufferPointer { Data(buffer: $0) },
                                  sharpness: q.sharpness, exposure: q.exposure, face: q.face)
    }

    /// Ranks inside a group: sharpness relative to the sharpest, exposure, faces when present.
    private static func score(_ members: [Scored]) -> [Scored] {
        let maxSharp = max(members.map(\.sharpness).max() ?? 1, 1e-9)
        let hasFaces = members.contains { $0.face != nil }
        return members.map { m in
            var m = m
            let sharp = m.sharpness / maxSharp
            m.score = hasFaces ? 0.4 * sharp + 0.3 * (m.face ?? 0) + 0.3 * m.exposure
                               : 0.6 * sharp + 0.4 * m.exposure
            return m
        }
    }

    /// How well lit a photo is, 0...1, from its brightness histogram, as a photographer judges it:
    /// - Clipping: blown highlights cost most (detail is gone for good), crushed shadows less.
    /// - Exposure: the median brightness near the middle (about 46% grey in display values).
    /// - Tonal range: shadows to highlights spread over most of the scale (not flat or murky).
    /// - Faces: when there are faces, their own brightness counts for half: a well lit face
    ///   matters more than the background (it should sit around 55%, without clipping).
    static func lighting(gray: [UInt8], width w: Int, height h: Int, faces: [CGRect]) -> Double {
        guard w > 0, h > 0, gray.count >= w * h else { return 0.5 }
        var hist = [Int](repeating: 0, count: 256)
        for v in gray { hist[Int(v)] += 1 }
        let total = Double(gray.count)
        func pct(_ q: Double) -> Double {
            let target = q * total
            var acc = 0.0
            for i in 0..<256 {
                acc += Double(hist[i])
                if acc >= target { return Double(i) / 255 }
            }
            return 1
        }
        let blown = Double(hist[250...].reduce(0, +)) / total
        let crushed = Double(hist[...5].reduce(0, +)) / total
        let clip = min(1, 6 * blown + 3 * crushed)
        let mid = 1 - min(1, abs(pct(0.5) - 0.46) / 0.35)
        let range = max(0, min(1, (pct(0.98) - pct(0.02) - 0.35) / 0.45))
        var score = 0.45 * mid + 0.25 * range + 0.30 * (1 - clip)
        // Faces: Vision boxes are 0...1 with the origin at the bottom left; bitmap rows start at the top.
        var sum = 0.0, n = 0.0, faceBlown = 0.0
        for box in faces {
            let x0 = max(0, Int(box.minX * Double(w))), x1 = min(w, Int(box.maxX * Double(w)))
            let y0 = max(0, Int((1 - box.maxY) * Double(h))), y1 = min(h, Int((1 - box.minY) * Double(h)))
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let v = Double(gray[y * w + x]) / 255
                    sum += v; n += 1
                    if v > 0.97 { faceBlown += 1 }
                }
            }
        }
        if n > 0 {
            let faceLevel = 1 - min(1, abs(sum / n - 0.55) / 0.35)
            let faceScore = max(0, faceLevel - 4 * faceBlown / n)
            score = 0.5 * score + 0.5 * faceScore
        }
        return score
    }

    private static func featurePrint(_ cg: CGImage) -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        do {
            try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        } catch {
            return nil
        }
        guard let obs = request.results?.first as? VNFeaturePrintObservation, obs.elementType == .float else { return nil }
        return obs.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(obs.elementCount)) }
    }

    private static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in 0..<a.count { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        return dot / max(sqrt(na) * sqrt(nb), 1e-9)
    }

    private static func measure(_ cg: CGImage) -> (sharpness: Double, exposure: Double, face: Double?) {
        // Grey copy at most 512 px wide for the focus measure.
        let w = min(cg.width, 512), h = max(1, Int(Double(cg.height) * Double(w) / Double(max(cg.width, 1))))
        var gray = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = gray.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        var sharpness = 0.0
        if ok, w > 2, h > 2 {
            var sum = 0.0, sum2 = 0.0, n = 0.0
            for y in 1..<(h - 1) {
                for x in 1..<(w - 1) {
                    let c = Double(gray[y * w + x])
                    let lap = Double(gray[(y - 1) * w + x]) + Double(gray[(y + 1) * w + x])
                        + Double(gray[y * w + x - 1]) + Double(gray[y * w + x + 1]) - 4 * c
                    sum += lap; sum2 += lap * lap; n += 1
                }
            }
            let mean = sum / n
            sharpness = sum2 / n - mean * mean
        }
        var face: Double?
        var boxes: [CGRect] = []
        let faces = VNDetectFaceCaptureQualityRequest()
        if (try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([faces])) != nil,
           let results = faces.results, !results.isEmpty {
            face = results.compactMap { $0.faceCaptureQuality.map(Double.init) }.max()
            boxes = results.map(\.boundingBox)
        }
        let exposure = ok ? lighting(gray: gray, width: w, height: h, faces: boxes) : 0.5
        return (sharpness, exposure, face)
    }
}

/// Each photo's feature print and quality scores, kept in Caches between scans.
actor SimilarIndex {
    struct Entry: Codable {
        var print: Data
        var sharpness: Double
        var exposure: Double
        var face: Double?
        var floats: [Float] {
            print.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
    }

    static let shared = SimilarIndex()
    private var entries: [String: Entry]
    private var dirty = 0
    private let url: URL

    init() {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        url = dir.appendingPathComponent("similar-index-v2.plist")
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("similar-index.plist"))
        if let data = try? Data(contentsOf: url),
           let saved = try? PropertyListDecoder().decode([String: Entry].self, from: data) {
            entries = saved
        } else {
            entries = [:]
        }
    }

    func entry(_ id: String) -> Entry? { entries[id] }

    func missing(_ ids: [String]) -> Set<String> { Set(ids.filter { entries[$0] == nil }) }

    func set(_ id: String, _ e: Entry, saveEvery: Int) {
        entries[id] = e
        dirty += 1
        if dirty >= saveEvery { save() }
    }

    /// Forgets photos that are gone, so the file doesn't grow forever.
    func prune(keeping ids: Set<String>) {
        let before = entries.count
        entries = entries.filter { ids.contains($0.key) }
        if entries.count != before { dirty += 1 }
    }

    func save() {
        guard dirty > 0 else { return }
        let enc = PropertyListEncoder()
        enc.outputFormat = .binary
        if let data = try? enc.encode(entries) { try? data.write(to: url, options: .atomic) }
        dirty = 0
    }
}
