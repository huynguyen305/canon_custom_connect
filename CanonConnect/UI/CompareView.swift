import SwiftUI
import EOSCore

/// Compares photos two at a time, like Lightroom's Compare view: the chosen photo ("Select")
/// against one candidate. Top and bottom in portrait, side by side in landscape. Zoom and pan
/// are linked, so the same detail shows in both. Arrows move through the candidates; Swap makes
/// the candidate the new select.
struct CompareView: View {
    let items: [CapturedItem]
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize

    @State private var selectID: String
    @State private var candidateID: String
    @State private var removed: Set<String> = []
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var confirmDelete = false

    init(items: [CapturedItem]) {
        self.items = items
        _selectID = State(initialValue: items.first?.id ?? "")
        _candidateID = State(initialValue: items.dropFirst().first?.id ?? items.first?.id ?? "")
    }

    private var live: [CapturedItem] { items.filter { !removed.contains($0.id) } }
    private var candidates: [CapturedItem] { live.filter { $0.id != selectID } }
    private var select: CapturedItem? { live.first { $0.id == selectID } }
    private var candidate: CapturedItem? { live.first { $0.id == candidateID } }

    var body: some View {
        NavigationStack {
            Group {
                if vSize == .compact {
                    HStack(spacing: 2) { panes }
                } else {
                    VStack(spacing: 2) { panes }
                }
            }
            .background(Color.black)
            .gesture(MagnificationGesture()
                .onChanged { v in scale = min(6, max(1, baseScale * v)) }
                .onEnded { _ in
                    baseScale = scale
                    if scale <= 1.01 { withAnimation { scale = 1; baseScale = 1; offset = .zero; baseOffset = .zero } }
                })
            .simultaneousGesture(DragGesture()
                .onChanged { v in
                    guard scale > 1.01 else { return }
                    offset = CGSize(width: baseOffset.width + v.translation.width, height: baseOffset.height + v.translation.height)
                }
                .onEnded { _ in baseOffset = offset })
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.3)) {
                    if scale > 1.01 { scale = 1; baseScale = 1; offset = .zero; baseOffset = .zero } else { scale = 2.5; baseScale = 2.5 }
                }
            }
            .safeAreaInset(edge: .bottom) { controls }
            .navigationTitle(tr("So sánh"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Xong")) { dismiss() } }
            .confirmationDialog(tr("Xoá ảnh đang so?"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(tr("Xoá ảnh đang so"), role: .destructive) { deleteCandidate() }
                Button(tr("Huỷ"), role: .cancel) {}
            } message: {
                Text(candidate?.inPhotos == true ? tr("Ảnh vào mục Đã xoá gần đây của Ảnh. Ảnh trên thẻ nhớ vẫn còn.")
                                                 : tr("Ảnh trên thẻ nhớ vẫn còn."))
            }
        }
    }

    @ViewBuilder
    private var panes: some View {
        ComparePane(item: select, label: tr("CHỌN"), scale: scale, offset: offset)
        ComparePane(item: candidate, label: tr("ỨNG VIÊN"), scale: scale, offset: offset)
    }

    private var controls: some View {
        HStack(spacing: 16) {
            Button { step(-1) } label: { Image(systemName: "chevron.left") }
                .disabled(candidates.count < 2)
            Text(position).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Button { step(1) } label: { Image(systemName: "chevron.right") }
                .disabled(candidates.count < 2)
            Spacer()
            Button {
                guard candidate != nil else { return }
                let old = selectID
                selectID = candidateID
                candidateID = old
            } label: { Label(tr("Đổi chỗ"), systemImage: "arrow.up.arrow.down") }
                .disabled(candidate == nil || candidateID == selectID)
            Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                .disabled(candidate == nil || candidateID == selectID)
        }
        .buttonStyle(.bordered)
        .padding()
        .background(.bar)
    }

    private var position: String {
        guard let i = candidates.firstIndex(where: { $0.id == candidateID }) else { return "" }
        return "\(i + 1)/\(candidates.count)"
    }

    private func step(_ d: Int) {
        guard !candidates.isEmpty else { return }
        let i = candidates.firstIndex { $0.id == candidateID } ?? 0
        candidateID = candidates[(i + d + candidates.count) % candidates.count].id
    }

    private func deleteCandidate() {
        guard let c = candidate else { return }
        Task {
            await captures.deleteItems([c.id])
            guard !captures.items.contains(where: { $0.id == c.id }) else { return }
            removed.insert(c.id)
            if let next = candidates.first { candidateID = next.id } else { dismiss() }
        }
    }
}

private struct ComparePane: View {
    let item: CapturedItem?
    let label: String
    let scale: CGFloat
    let offset: CGSize
    @EnvironmentObject var captures: CaptureCoordinator
    @State private var image: UIImage?
    @State private var exif: String?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(scale)
                        .offset(offset)
                } else if item != nil {
                    ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(label).font(.caption2.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Color.accentColor, in: Capsule())
                    if let item { Text(item.name).font(.caption2).foregroundStyle(.white.opacity(0.8)) }
                    if let exif { ExifBadge(text: exif, compact: false) }
                }
                .padding(8)
            }
            .clipped()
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

/// Near-identical photos in groups, the suggested best one marked. Tap a group to compare it.
struct SimilarGroupsView: View {
    let items: [CapturedItem]
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SimilarGroups.thresholdKey) private var looseness = SimilarGroups.defaultThreshold

    @State private var groups: [SimilarGroups.Group]?
    @State private var progress: (Int, Int) = (0, 0)
    @State private var comparing: [CapturedItem]?
    @State private var keepBestOf: [SimilarGroups.Group]?
    @State private var reviewing: [SimilarGroups.Group]?

    var body: some View {
        NavigationStack {
            Group {
                if let groups {
                    if groups.isEmpty {
                        Text(tr("Không thấy ảnh nào gần giống nhau.")).foregroundStyle(.secondary)
                    } else {
                        List {
                            Section {
                                Button { reviewing = groups } label: {
                                    Label(tr("Duyệt từng ảnh bằng cách vuốt"), systemImage: "hand.draw")
                                }
                                Button(role: .destructive) { keepBestOf = groups } label: {
                                    Label(tr("Giữ ảnh tốt nhất ở mọi nhóm"), systemImage: "star")
                                }
                            } footer: {
                                Text(tr("%@ nhóm, %@ ảnh có thể bỏ.", "\(groups.count)", "\(groups.reduce(0) { $0 + $1.members.count - 1 })"))
                            }
                            ForEach(groups) { g in
                                Section {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(g.members.sorted { $0.score > $1.score }) { m in
                                                Thumbnail(item: m.item)
                                                    .frame(width: 90)
                                                    .overlay(alignment: .topTrailing) {
                                                        HStack(spacing: 2) {
                                                            if m.id == g.bestLight?.id {
                                                                Image(systemName: "sun.max.fill").foregroundStyle(.orange)
                                                            }
                                                            if m.id == g.best?.id {
                                                                Image(systemName: "star.fill").foregroundStyle(.yellow)
                                                            }
                                                        }
                                                        .padding(4)
                                                    }
                                                    .overlay(alignment: .bottomTrailing) {
                                                        Text(String(format: "%.0f", m.score * 100))
                                                            .font(.system(size: 9, weight: .bold)).padding(2)
                                                            .background(.black.opacity(0.6)).foregroundStyle(.white)
                                                    }
                                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                            }
                                        }
                                    }
                                    HStack {
                                        Button(tr("So sánh")) {
                                            comparing = g.members.sorted { $0.score > $1.score }.map(\.item)
                                        }
                                        Spacer()
                                        Button(tr("Vuốt để duyệt")) { reviewing = [g] }
                                        Spacer()
                                        Button(tr("Giữ ảnh tốt nhất"), role: .destructive) { keepBestOf = [g] }
                                    }
                                    .buttonStyle(.borderless)
                                } header: {
                                    Text(tr("%@ ảnh · gợi ý: %@", "\(g.members.count)", g.reason))
                                }
                            }
                        }
                    }
                } else {
                    VStack(spacing: 12) {
                        ProgressView(value: Double(progress.0), total: Double(max(progress.1, 1)))
                        Text(tr("Đang phân tích ảnh mới %@/%@…", "\(progress.0)", "\(progress.1)")).font(.caption)
                    }
                    .padding()
                }
            }
            .navigationTitle(tr("Ảnh giống nhau"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Xong")) { dismiss() } }
            .task { await run() }
            .sheet(isPresented: Binding(get: { comparing != nil }, set: { if !$0 { comparing = nil; dropDeleted() } })) {
                CompareView(items: comparing ?? []).environmentObject(captures)
            }
            .fullScreenCover(isPresented: Binding(get: { reviewing != nil }, set: { if !$0 { reviewing = nil; dropDeleted() } })) {
                SwipeReviewView(groups: reviewing ?? []) { dropDeleted() }.environmentObject(captures)
            }
            .confirmationDialog(tr("Giữ ảnh tốt nhất?"), isPresented: Binding(get: { keepBestOf != nil }, set: { if !$0 { keepBestOf = nil } }),
                                titleVisibility: .visible) {
                Button(tr("Xoá %@ ảnh còn lại", "\(doomed.count)"), role: .destructive) {
                    let ids = Set(doomed.map(\.id))
                    keepBestOf = nil
                    Task {
                        await captures.deleteItems(ids)
                        dropDeleted()
                    }
                }
                Button(tr("Huỷ"), role: .cancel) { keepBestOf = nil }
            } message: {
                Text(tr("Mỗi nhóm giữ lại ảnh có sao. Ảnh đã lưu trong Ảnh của iPhone sẽ vào mục Đã xoá gần đây; ảnh trên thẻ nhớ vẫn còn."))
            }
        }
    }

    private var doomed: [CapturedItem] {
        (keepBestOf ?? []).flatMap { g in g.members.filter { $0.id != g.best?.id }.map(\.item) }
    }

    /// Takes deleted photos out of the groups without scanning again.
    private func dropDeleted() {
        guard let current = groups else { return }
        let alive = Set(captures.items.map(\.id))
        groups = current.compactMap { g in
            var g = g
            g.members = g.members.filter { alive.contains($0.id) }
            return g.members.count >= 2 ? g : nil
        }
    }

    private func run() async {
        let list = captures.items
        groups = await SimilarGroups.find(items: list, looseness: looseness) { done, total in
            Task { @MainActor in progress = (done, total) }
        }
    }
}
