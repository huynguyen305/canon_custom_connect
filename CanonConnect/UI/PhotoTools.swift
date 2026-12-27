import SwiftUI
import CoreImage
import ImageIO
import EOSCore

// MARK: - Zoom, pan and swipe down to close

/// A photo that zooms like the Photos app: pinch or double-tap to zoom, drag to look around when
/// zoomed, swipe down (when not zoomed) to close the viewer. `zoomed` lets the viewer stop paging
/// while the user pans a zoomed photo.
struct ZoomablePhoto: View {
    let image: UIImage
    @Binding var zoomed: Bool
    var onDismiss: () -> Void

    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var dragDown: CGFloat = 0
    @State private var vertical: Bool?

    var body: some View {
        GeometryReader { geo in
            Image(uiImage: image).resizable().scaledToFit()
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(scale)
                .offset(x: offset.width, y: offset.height + dragDown)
                .opacity(1 - Double(min(abs(dragDown) / 500, 0.4)))
                .contentShape(Rectangle())
                .gesture(magnify)
                .simultaneousGesture(scale > 1.01 ? pan(geo.size) : nil)
                .simultaneousGesture(scale <= 1.01 ? swipeDown : nil)
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.3)) {
                        if scale > 1.01 { reset() } else { scale = 2.5; baseScale = 2.5; zoomed = true }
                    }
                }
        }
    }

    private var magnify: some Gesture {
        MagnificationGesture()
            .onChanged { v in
                // Lock paging from the first moment of a pinch, so two fingers never slide
                // to the next photo.
                zoomed = true
                scale = min(6, max(1, baseScale * v))
            }
            .onEnded { _ in
                baseScale = scale
                if scale <= 1.01 { withAnimation(.spring(response: 0.3)) { reset() } } else { zoomed = true }
            }
    }

    private func pan(_ size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { v in
                let maxX = (scale - 1) * size.width / 2, maxY = (scale - 1) * size.height / 2
                offset = CGSize(width: min(maxX, max(-maxX, baseOffset.width + v.translation.width)),
                                height: min(maxY, max(-maxY, baseOffset.height + v.translation.height)))
            }
            .onEnded { _ in baseOffset = offset }
    }

    private var swipeDown: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                if vertical == nil { vertical = abs(v.translation.height) > abs(v.translation.width) }
                if vertical == true { dragDown = v.translation.height }
            }
            .onEnded { v in
                if vertical == true, abs(v.translation.height) > 120 || abs(v.predictedEndTranslation.height) > 300 {
                    onDismiss()
                } else {
                    withAnimation(.spring(response: 0.3)) { dragDown = 0 }
                }
                vertical = nil
            }
    }

    private func reset() {
        scale = 1; baseScale = 1; offset = .zero; baseOffset = .zero; zoomed = false
    }
}

// MARK: - Shooting info overlay

enum ExifDisplay {
    static let viewerKey = "exifOverlay"
    static let thumbsKey = "exifOnThumbs"
}

/// Lightroom-style line of ISO, shutter speed, aperture (and focal length, compensation).
struct ExifBadge: View {
    let text: String
    var compact = false

    var body: some View {
        Text(text)
            .font(compact ? .system(size: 8, weight: .semibold, design: .monospaced)
                          : .system(.caption, design: .monospaced).weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 3 : 8).padding(.vertical, compact ? 1 : 4)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: compact ? 3 : 6))
    }
}

// MARK: - Pager

/// Swipe between photos. Unlike a paging TabView, it only moves for a one-way sideways drag and
/// never while a photo is zoomed or being pinched (`locked`), so zooming can't slide to the next
/// photo. Only the photo on screen and its two neighbours are built.
struct PhotoPager<Item: Identifiable, Page: View>: View where Item.ID == String {
    let items: [Item]
    @Binding var selection: String
    @Binding var locked: Bool
    let page: (Item) -> Page

    @State private var dragX: CGFloat = 0
    @State private var horizontal: Bool?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let idx = items.firstIndex { $0.id == selection } ?? 0
            let lo = max(0, idx - 1), hi = min(items.count - 1, idx + 1)
            ZStack {
                if !items.isEmpty {
                    ForEach(Array(items[lo...hi])) { item in
                        let i = items.firstIndex { $0.id == item.id } ?? idx
                        page(item)
                            .frame(width: w, height: geo.size.height)
                            .offset(x: CGFloat(i - idx) * (w + 20) + dragX)
                    }
                }
            }
            .frame(width: w, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 15)
                    .onChanged { v in
                        if locked {
                            horizontal = false
                            if dragX != 0 { withAnimation(.spring(response: 0.25)) { dragX = 0 } }
                            return
                        }
                        if horizontal == nil { horizontal = abs(v.translation.width) > abs(v.translation.height) * 1.2 }
                        guard horizontal == true else { return }
                        var x = v.translation.width
                        if (idx == 0 && x > 0) || (idx == items.count - 1 && x < 0) { x /= 3 }
                        dragX = x
                    }
                    .onEnded { v in
                        defer { horizontal = nil }
                        guard horizontal == true, !locked else {
                            withAnimation(.spring(response: 0.3)) { dragX = 0 }
                            return
                        }
                        let t = v.translation.width, p = v.predictedEndTranslation.width
                        var next = idx
                        if (t < -w * 0.25 || p < -w * 0.5), idx < items.count - 1 { next = idx + 1 }
                        if (t > w * 0.25 || p > w * 0.5), idx > 0 { next = idx - 1 }
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
                            dragX = 0
                            selection = items[next].id
                        }
                    }
            )
        }
    }
}

// MARK: - Grid pinch

/// Pinch on a thumbnail grid to change how many photos fit across, as in the Photos app.
enum GridDensity {
    static let key = "gridColumns"
    static let steps = [2, 3, 4, 5, 7]

    static func next(_ current: Int, pinch scale: CGFloat) -> Int {
        let i = steps.firstIndex(of: current) ?? 2
        if scale > 1.15 { return steps[max(0, i - 1)] }
        if scale < 0.87 { return steps[min(steps.count - 1, i + 1)] }
        return current
    }

    /// While pinching: the step nearest to the starting count divided by the pinch scale, so the
    /// grid rearranges as the fingers move, not only when they lift.
    static func live(start: Int, scale: CGFloat) -> Int {
        let target = Double(start) / Double(max(scale, 0.05))
        return steps.min { abs(Double($0) - target) < abs(Double($1) - target) } ?? start
    }

    static func columns(_ n: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: max(1, n))
    }
}

// MARK: - Info panel

/// Shooting details, histogram and file facts for one photo.
struct PhotoInfoView: View {
    let load: () async -> (PhotoMeta, Histogram?)
    @Environment(\.dismiss) private var dismiss
    @State private var meta: PhotoMeta?
    @State private var histogram: Histogram?

    var body: some View {
        NavigationStack {
            Group {
                if let meta {
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 6) {
                                if !meta.headline.isEmpty { Text(meta.headline).font(.headline) }
                                if !meta.summary.isEmpty {
                                    Text(meta.summary).font(.system(.subheadline, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                if let histogram {
                                    HistogramView(histogram: histogram).frame(height: 90).padding(.top, 4)
                                    HStack {
                                        if histogram.clippedShadows > 0.01 {
                                            Label(tr("Mất chi tiết vùng tối %@%%", String(format: "%.0f", histogram.clippedShadows * 100)),
                                                  systemImage: "exclamationmark.triangle")
                                        }
                                        Spacer()
                                        if histogram.clippedHighlights > 0.01 {
                                            Label(tr("Cháy sáng %@%%", String(format: "%.0f", histogram.clippedHighlights * 100)),
                                                  systemImage: "exclamationmark.triangle")
                                        }
                                    }
                                    .font(.caption2).foregroundStyle(.orange)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        ForEach(meta.groups) { group in
                            Section(group.title) {
                                ForEach(group.rows) { row in
                                    LabeledContent(row.label, value: row.value)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(tr("Thông tin ảnh"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Xong")) { dismiss() } }
        }
        .presentationDetents([.medium, .large])
        .task {
            let (m, h) = await load()
            meta = m
            histogram = h
        }
    }
}
