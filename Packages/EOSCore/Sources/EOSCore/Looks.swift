import Foundation

/// An original colour "look", described by parameters instead of a copied file.
/// Rendered into a 3D LUT (RGBA float cube) that Core Image's CIColorCube uses for
/// both live view preview and the styled copy saved after each shot.
public struct LookRecipe: Codable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var family: String

    public var exposure: Double = 0          // stops, applied as gain
    public var contrast: Double = 0          // -1...1, S-curve strength
    public var fade: Double = 0              // 0...0.3, lifts blacks
    public var highlightRolloff: Double = 0  // 0...0.3, compresses whites
    public var saturation: Double = 1        // 0...2
    public var warmth: Double = 0            // -1...1 (blue to amber)
    public var tint: Double = 0              // -1...1 (green to magenta)
    public var shadowHue: Double = 0         // degrees
    public var shadowAmount: Double = 0      // 0...0.3
    public var highlightHue: Double = 0      // degrees
    public var highlightAmount: Double = 0   // 0...0.3
    public var monochrome: Bool = false
    public var monoMix: [Double] = [0.299, 0.587, 0.114]

    public init(id: String, name: String, family: String) {
        self.id = id
        self.name = name
        self.family = family
    }

    public static let neutral = LookRecipe(id: "neutral", name: "Gốc (không style)", family: "Gốc")
}

public enum LUTBuilder {
    /// Returns RGBA float data in CIColorCube order (red varies fastest, then green, then blue).
    public static func cube(for look: LookRecipe, dimension: Int = 25) -> [Float] {
        var out = [Float](repeating: 0, count: dimension * dimension * dimension * 4)
        let n = Double(dimension - 1)
        var i = 0
        for b in 0..<dimension {
            for g in 0..<dimension {
                for r in 0..<dimension {
                    let rgb = apply(look, (Double(r) / n, Double(g) / n, Double(b) / n))
                    out[i] = Float(rgb.0)
                    out[i + 1] = Float(rgb.1)
                    out[i + 2] = Float(rgb.2)
                    out[i + 3] = 1
                    i += 4
                }
            }
        }
        return out
    }

    public static func apply(_ l: LookRecipe, _ input: (Double, Double, Double)) -> (Double, Double, Double) {
        var (r, g, b) = input
        // 1. Exposure gain
        let gain = pow(2, l.exposure)
        r *= gain; g *= gain; b *= gain
        // 2. White balance shift
        r *= 1 + 0.12 * l.warmth
        b *= 1 - 0.12 * l.warmth
        g *= 1 - 0.06 * l.tint
        // 3. Contrast S-curve around mid grey
        r = sCurve(clamp(r), l.contrast); g = sCurve(clamp(g), l.contrast); b = sCurve(clamp(b), l.contrast)
        // 4. Fade and highlight roll-off
        let lo = l.fade, hi = 1 - l.highlightRolloff
        r = lo + r * (hi - lo); g = lo + g * (hi - lo); b = lo + b * (hi - lo)
        // 5. Saturation around Rec.709 luma
        var y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        r = y + (r - y) * l.saturation; g = y + (g - y) * l.saturation; b = y + (b - y) * l.saturation
        // 6. Split toning
        y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let sw = pow(1 - clamp(y), 2) * l.shadowAmount
        let hw = pow(clamp(y), 2) * l.highlightAmount
        let sc = hueColor(l.shadowHue), hc = hueColor(l.highlightHue)
        r += (sc.0 - 0.5) * sw + (hc.0 - 0.5) * hw
        g += (sc.1 - 0.5) * sw + (hc.1 - 0.5) * hw
        b += (sc.2 - 0.5) * sw + (hc.2 - 0.5) * hw
        // 7. Monochrome
        if l.monochrome {
            let m = l.monoMix
            let v = r * m[0] + g * m[1] + b * m[2]
            let tone = (sc.0 - 0.5) * l.shadowAmount * 0.5
            r = v + tone; g = v; b = v - tone
        }
        return (clamp(r), clamp(g), clamp(b))
    }

    static func sCurve(_ x: Double, _ k: Double) -> Double {
        // Blend between identity and a smoothstep-like curve; negative k flattens.
        let s = x * x * (3 - 2 * x)
        return clamp(x + k * (s - x))
    }

    static func hueColor(_ deg: Double) -> (Double, Double, Double) {
        let h = (deg.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
        switch Int(h) {
        case 0: return (1, x, 0)
        case 1: return (x, 1, 0)
        case 2: return (0, 1, x)
        case 3: return (0, x, 1)
        case 4: return (x, 0, 1)
        default: return (1, 0, x)
        }
    }

    @inline(__always) static func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
}

/// Deterministic generator for the built-in library. Every look is computed from
/// family ranges and a seeded random generator, so the library is original to this app
/// and reproducible across installs (same seed, same looks).
public enum LookLibrary {
    public struct Family {
        public let name: String
        public let tag: String
        public let configure: (inout LookRecipe, inout SeededRandom) -> Void
    }

    public static let variantsPerFamily = 45

    public static let families: [Family] = [
        Family(name: "Trung tính", tag: "NEU") { l, r in
            l.contrast = r.range(-0.1, 0.25); l.saturation = r.range(0.9, 1.1); l.warmth = r.range(-0.1, 0.1)
        },
        Family(name: "Chân dung mềm", tag: "POR") { l, r in
            l.contrast = r.range(-0.2, 0.1); l.saturation = r.range(0.8, 1.0); l.warmth = r.range(0.05, 0.3)
            l.highlightRolloff = r.range(0.02, 0.1); l.tint = r.range(-0.05, 0.15)
        },
        Family(name: "Phong cảnh rực", tag: "LND") { l, r in
            l.contrast = r.range(0.2, 0.5); l.saturation = r.range(1.15, 1.5); l.warmth = r.range(-0.15, 0.15)
        },
        Family(name: "Đường phố mờ", tag: "STR") { l, r in
            l.contrast = r.range(0.0, 0.3); l.saturation = r.range(0.6, 0.9); l.fade = r.range(0.04, 0.12)
            l.shadowHue = r.range(180, 230); l.shadowAmount = r.range(0.03, 0.12)
        },
        Family(name: "Phim ấm", tag: "FWM") { l, r in
            l.contrast = r.range(0.05, 0.3); l.saturation = r.range(0.85, 1.1); l.warmth = r.range(0.2, 0.5)
            l.fade = r.range(0.02, 0.08); l.highlightHue = r.range(30, 50); l.highlightAmount = r.range(0.05, 0.15)
        },
        Family(name: "Phim lạnh", tag: "FCL") { l, r in
            l.contrast = r.range(0.05, 0.3); l.saturation = r.range(0.8, 1.0); l.warmth = r.range(-0.45, -0.15)
            l.fade = r.range(0.02, 0.08); l.shadowHue = r.range(190, 220); l.shadowAmount = r.range(0.05, 0.15)
        },
        Family(name: "Xanh ngọc và hổ phách", tag: "TAM") { l, r in
            l.contrast = r.range(0.15, 0.4); l.saturation = r.range(0.95, 1.2)
            l.shadowHue = r.range(175, 200); l.shadowAmount = r.range(0.1, 0.25)
            l.highlightHue = r.range(25, 45); l.highlightAmount = r.range(0.08, 0.2)
        },
        Family(name: "Đen trắng", tag: "MON") { l, r in
            l.monochrome = true; l.contrast = r.range(0.0, 0.6); l.fade = r.range(0, 0.08)
            let red = r.range(0.15, 0.6), green = r.range(0.25, 0.7)
            l.monoMix = [red, green, max(0, 1 - red - green)]
            l.shadowHue = r.range(20, 220); l.shadowAmount = r.range(0, 0.1)
        },
        Family(name: "Pastel nhạt", tag: "PAS") { l, r in
            l.contrast = r.range(-0.35, -0.1); l.saturation = r.range(0.7, 0.95); l.fade = r.range(0.08, 0.18)
            l.exposure = r.range(0.05, 0.3); l.highlightHue = r.range(300, 360); l.highlightAmount = r.range(0.03, 0.1)
        },
        Family(name: "Nhiệt đới", tag: "TRP") { l, r in
            l.contrast = r.range(0.1, 0.35); l.saturation = r.range(1.1, 1.4); l.warmth = r.range(0.05, 0.25)
            l.tint = r.range(-0.2, 0.0); l.highlightHue = r.range(45, 70); l.highlightAmount = r.range(0.03, 0.1)
        },
        Family(name: "Thành phố đêm", tag: "NGT") { l, r in
            l.contrast = r.range(0.2, 0.45); l.saturation = r.range(0.9, 1.25); l.warmth = r.range(-0.3, 0.1)
            l.shadowHue = r.range(200, 260); l.shadowAmount = r.range(0.08, 0.2)
            l.highlightHue = r.range(15, 40); l.highlightAmount = r.range(0.05, 0.15)
        },
        Family(name: "Giờ vàng", tag: "GLD") { l, r in
            l.contrast = r.range(0.05, 0.25); l.saturation = r.range(1.0, 1.2); l.warmth = r.range(0.3, 0.6)
            l.highlightHue = r.range(35, 55); l.highlightAmount = r.range(0.08, 0.2); l.highlightRolloff = r.range(0.0, 0.08)
        },
    ]

    /// 12 families x 45 variants = 540 looks, plus the neutral baseline.
    public static func all(seed: UInt64 = 0x5EED_C0DE) -> [LookRecipe] {
        var out: [LookRecipe] = [LookRecipe.neutral]
        for (fi, fam) in families.enumerated() {
            var rng = SeededRandom(seed: seed &+ UInt64(fi) &* 0x9E37_79B9_7F4A_7C15)
            for v in 1...variantsPerFamily {
                var look = LookRecipe(id: "\(fam.tag)-\(String(format: "%02d", v))",
                                      name: "\(fam.name) \(String(format: "%02d", v))",
                                      family: fam.name)
                fam.configure(&look, &rng)
                out.append(look)
            }
        }
        return out
    }
}

/// SplitMix64: small, fast and deterministic across platforms.
public struct SeededRandom {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    public mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * unit() }
}

/// Parser for Adobe/Resolve-style .cube 3D LUT files the user owns.
public enum CubeLUTParser {
    public struct LUT: Equatable {
        public var title: String?
        public var dimension: Int
        /// RGBA floats in CIColorCube order.
        public var rgba: [Float]
    }

    public enum ParseError: Error, Equatable {
        case missingSize
        case wrongValueCount(expected: Int, found: Int)
        case badLine(Int)
        case tooLarge(Int)
    }

    public static func parse(_ text: String) throws -> LUT {
        var size: Int?
        var title: String?
        var values: [Float] = []
        var domainMin: [Float] = [0, 0, 0], domainMax: [Float] = [1, 1, 1]
        for (lineNo, raw) in text.split(whereSeparator: \.isNewline).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            switch parts[0].uppercased() {
            case "TITLE":
                title = line.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            case "LUT_3D_SIZE":
                guard parts.count > 1, let s = Int(parts[1]) else { throw ParseError.badLine(lineNo + 1) }
                guard s >= 2 && s <= 65 else { throw ParseError.tooLarge(s) }
                size = s
                values.reserveCapacity(s * s * s * 3)
            case "DOMAIN_MIN":
                domainMin = parts.dropFirst().compactMap { Float($0) }
            case "DOMAIN_MAX":
                domainMax = parts.dropFirst().compactMap { Float($0) }
            case "LUT_1D_SIZE", "LUT_3D_INPUT_RANGE":
                continue
            default:
                let nums = parts.compactMap { Float($0) }
                guard nums.count == 3 else { throw ParseError.badLine(lineNo + 1) }
                values.append(contentsOf: nums)
            }
        }
        guard let n = size else { throw ParseError.missingSize }
        let expected = n * n * n * 3
        guard values.count == expected else { throw ParseError.wrongValueCount(expected: expected, found: values.count) }
        // .cube data order is red fastest, which matches CIColorCube; normalise domain and add alpha.
        var rgba = [Float](); rgba.reserveCapacity(n * n * n * 4)
        for i in stride(from: 0, to: values.count, by: 3) {
            for c in 0..<3 {
                let lo = domainMin.count == 3 ? domainMin[c] : 0
                let hi = domainMax.count == 3 ? domainMax[c] : 1
                rgba.append(min(1, max(0, (values[i + c] - lo) / max(hi - lo, 1e-6))))
            }
            rgba.append(1)
        }
        return LUT(title: title, dimension: n, rgba: rgba)
    }
}
