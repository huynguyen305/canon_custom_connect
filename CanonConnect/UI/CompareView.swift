import SwiftUI
import EOSCore

/// Compares photos two at a time: the one to keep above, a candidate below (side by side in
/// landscape). Zoom and pan are linked, so the same detail shows in both. Photos removed here
/// are only hidden; they are deleted together, with one question, after closing.
struct CompareView: View {
    let items: [CapturedItem]
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    @ObservedObject private var theme = Theme.shared

    @State private var keepID: String
    @State private var candidateID: String
    @State private var removed: [String] = []
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    init(items: [CapturedItem]) {
        self.items = items
        _keepID = State(initialValue: items.first?.id ?? "")
        _candidateID = State(initialValue: items.dropFirst().first?.id ?? "")
    }

    private var live: [CapturedItem] { items.filter { !captures.bin.contains($0.id) } }
    private var candidates: [CapturedItem] { live.filter { $0.id != keepID } }
    private var keep: CapturedItem? { live.first { $0.id == keepID } }
    private var candidate: CapturedItem? { candidates.first { $0.id == candidateID } }

    var body: some View {
        VStack(spacing: 0) {
            ToolBarRow(title: tr("So sánh"), subtitle: nil, leading: tr("Đóng"), onLeading: { dismiss() }) {
                Text(tr("%@ ảnh", "\(live.count)")).font(.footnote).foregroundStyle(Palette.dim)
            }
            panes
                .contentShape(Rectangle())
                .gesture(MagnificationGesture()
                    .onChanged { v in scale = min(6, max(1, baseScale * v)) }
                    .onEnded { _ in
                        baseScale = scale
                        if scale <= 1.01 { fit() }
                    })
                .simultaneousGesture(DragGesture()
                    .onChanged { v in
                        guard scale > 1.01 else { return }
                        offset = CGSize(width: baseOffset.width + v.translation.width, height: baseOffset.height + v.translation.height)
                    }
                    .onEnded { _ in baseOffset = offset })
                .onTapGesture(count: 2) { toggleZoom() }
            if !removed.isEmpty { RemovedBar(count: removed.count) { undo() }.padding(.top, 8) }
            strip
            HStack(spacing: 8) {
                wide(tr("Ảnh dưới đẹp hơn"), Palette.text) { swap(&keepID, &candidateID) }
                wide(tr("Bỏ ảnh dưới"), Palette.danger) { removeCandidate() }
            }
            .disabled(candidate == nil)
            .opacity(candidate == nil ? 0.4 : 1)
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
        .foregroundStyle(Palette.text)
        .background(Palette.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private var panes: some View {
        let layout = vSize == .compact ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 4))
        return layout {
            ComparePane(item: keep, label: tr("Giữ"), filled: true, scale: scale, offset: offset)
            ComparePane(item: candidate, label: tr("So với"), filled: false, scale: scale, offset: offset)
        }
    }

    private var strip: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(candidates) { c in
                        Button { candidateID = c.id } label: {
                            Thumbnail(item: c).frame(width: 46, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.id == candidateID ? theme.accent : .clear, lineWidth: 3))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
            }
            Button(scale > 1.01 ? tr("Vừa khung") : tr("Phóng to")) { toggleZoom() }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).frame(height: 44)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10))
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func wide(_ title: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(color)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func fit() {
        withAnimation(.spring(response: 0.3)) { scale = 1; baseScale = 1; offset = .zero; baseOffset = .zero }
    }

    private func toggleZoom() {
        if scale > 1.01 { fit() } else { withAnimation(.spring(response: 0.3)) { scale = 2.5; baseScale = 2.5 } }
    }

    private func removeCandidate() {
        guard let c = candidate else { return }
        let next = candidates.first { $0.id != c.id }
        captures.bin.insert(c.id)
        removed.append(c.id)
        if let next { candidateID = next.id } else { dismiss() }
    }

    private func undo() {
        guard let id = removed.popLast() else { return }
        captures.bin.remove(id)
        candidateID = id
    }
}

private struct ComparePane: View {
    let item: CapturedItem?
    let label: String
    let filled: Bool
    let scale: CGFloat
    let offset: CGSize
    @EnvironmentObject var captures: CaptureCoordinator
    @ObservedObject private var theme = Theme.shared
    @State private var image: UIImage?
    @State private var exif: String?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(scale)
                        .offset(offset)
                } else if item != nil {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .overlay(alignment: .topLeading) {
                Text(label).font(.footnote.weight(.bold))
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .foregroundStyle(filled ? Palette.ink : Palette.text)
                    .background(filled ? theme.accent : Palette.ground.opacity(0.8), in: RoundedRectangle(cornerRadius: 6))
                    .padding(12)
            }
            .overlay(alignment: .bottomLeading) {
                if let text = exif ?? item?.name {
                    Text(text).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Palette.ground.opacity(0.8), in: RoundedRectangle(cornerRadius: 6))
                        .padding(10)
                }
            }
        }
        .task(id: item?.id) {
            image = nil
            exif = nil
            guard let item else { return }
            image = await Thumbnail.image(for: item, maxPixel: 2200)
            exif = await captures.exifLine(for: item, fetch: false)
        }
    }
}
