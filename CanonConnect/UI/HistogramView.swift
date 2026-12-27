import SwiftUI

/// Red, green, blue and brightness histogram, as in a RAW editor.
struct HistogramView: View {
    let histogram: Histogram

    var body: some View {
        Canvas { ctx, size in
            let channels: [([Int], Color)] = [(histogram.red, .red), (histogram.green, .green),
                                              (histogram.blue, .blue), (histogram.luma, .white)]
            let peak = Double(channels.flatMap { $0.0.dropFirst().dropLast() }.max() ?? 1)
            for (bins, color) in channels {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, c) in bins.enumerated() {
                    let x = size.width * CGFloat(i) / 255
                    let y = size.height * (1 - CGFloat(min(1, Double(c) / max(peak, 1))))
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                ctx.fill(path, with: .color(color.opacity(color == .white ? 0.35 : 0.45)))
            }
        }
        .background(Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
