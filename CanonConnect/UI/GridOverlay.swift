import SwiftUI

enum GridStyle: String, CaseIterable, Identifiable {
    case none = "Không"
    case thirds = "1/3"
    case golden = "Tỉ lệ vàng"
    case spiral = "Xoắn ốc"
    case square = "Khung 1:1"
    case portrait45 = "Khung 4:5"
    case wide169 = "Khung 16:9"
    var id: String { rawValue }
}

struct GridOverlay: View {
    let style: GridStyle
    var spiralFlip = false

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            let line = GraphicsContext.Shading.color(.white.opacity(0.65))
            switch style {
            case .none:
                break
            case .thirds:
                ctx.stroke(Self.lines(in: rect, at: [1.0 / 3, 2.0 / 3]), with: line, lineWidth: 0.8)
            case .golden:
                ctx.stroke(Self.lines(in: rect, at: [0.382, 0.618]), with: line, lineWidth: 0.8)
            case .spiral:
                ctx.stroke(Self.spiral(in: rect, flip: spiralFlip), with: line, lineWidth: 1)
            case .square:
                Self.mask(ctx: ctx, rect: rect, inner: Self.centered(aspect: 1, in: rect))
            case .portrait45:
                Self.mask(ctx: ctx, rect: rect, inner: Self.centered(aspect: 4.0 / 5.0, in: rect))
            case .wide169:
                Self.mask(ctx: ctx, rect: rect, inner: Self.centered(aspect: 16.0 / 9.0, in: rect))
            }
        }
        .allowsHitTesting(false)
    }

    static func lines(in r: CGRect, at fractions: [CGFloat]) -> Path {
        var p = Path()
        for f in fractions {
            p.move(to: CGPoint(x: r.minX + r.width * f, y: r.minY))
            p.addLine(to: CGPoint(x: r.minX + r.width * f, y: r.maxY))
            p.move(to: CGPoint(x: r.minX, y: r.minY + r.height * f))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * f))
        }
        return p
    }

    static func centered(aspect: CGFloat, in r: CGRect) -> CGRect {
        if r.width / r.height > aspect {
            let w = r.height * aspect
            return CGRect(x: r.midX - w / 2, y: r.minY, width: w, height: r.height)
        }
        let h = r.width / aspect
        return CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h)
    }

    static func mask(ctx: GraphicsContext, rect: CGRect, inner: CGRect) {
        var outside = Path(rect)
        outside.addRect(inner)
        ctx.fill(outside, with: .color(.black.opacity(0.45)), style: FillStyle(eoFill: true))
        ctx.stroke(Path(inner), with: .color(.white.opacity(0.8)), lineWidth: 1)
    }

    /// Golden spiral built from quarter arcs inside successive golden-ratio squares.
    static func spiral(in r: CGRect, flip: Bool) -> Path {
        var p = Path()
        var box = r
        for i in 0..<10 {
            let side = min(box.width, box.height)
            guard side > 2 else { break }
            let square: CGRect
            let center: CGPoint
            let start: Angle
            switch i % 4 {
            case 0: // square on the left
                square = CGRect(x: box.minX, y: box.minY, width: side, height: side)
                center = CGPoint(x: square.maxX, y: square.maxY)
                start = .degrees(180)
                box = CGRect(x: square.maxX, y: box.minY, width: box.width - side, height: box.height)
            case 1: // square on top
                square = CGRect(x: box.minX, y: box.minY, width: side, height: side)
                center = CGPoint(x: square.minX, y: square.maxY)
                start = .degrees(270)
                box = CGRect(x: box.minX, y: square.maxY, width: box.width, height: box.height - side)
            case 2: // square on the right
                square = CGRect(x: box.maxX - side, y: box.minY, width: side, height: side)
                center = CGPoint(x: square.minX, y: square.minY)
                start = .degrees(0)
                box = CGRect(x: box.minX, y: box.minY, width: box.width - side, height: box.height)
            default: // square at the bottom
                square = CGRect(x: box.minX, y: box.maxY - side, width: side, height: side)
                center = CGPoint(x: square.maxX, y: square.minY)
                start = .degrees(90)
                box = CGRect(x: box.minX, y: box.minY, width: box.width, height: box.height - side)
            }
            p.addRect(square)
            p.addArc(center: center, radius: side, startAngle: start, endAngle: start + .degrees(90), clockwise: false)
        }
        if flip {
            return p.applying(CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -r.width, y: 0))
        }
        return p
    }
}
