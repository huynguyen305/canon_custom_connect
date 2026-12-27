import SwiftUI
import EOSCore

/// Finds near-identical photos and helps remove the extra ones: review by swiping, compare two
/// at a time, or keep the best of each group. Every way ends on the same check screen, where
/// photos can still be switched between keep and remove, and deletes with one question.
struct SimilarGroupsView: View {
    let items: [CapturedItem]
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SimilarGroups.thresholdKey) private var looseness = SimilarGroups.defaultThreshold
    @ObservedObject private var theme = Theme.shared

    private enum Page { case groups, review, check }

    @State private var found: [SimilarGroups.Group]?
    @State private var progress: (Int, Int) = (0, 0)
    @State private var page: Page = .groups
    /// Photos of the groups being decided on, best first, and the decisions so far.
    @State private var cards: [ReviewCard] = []
    @State private var position = 0
    @State private var keep: [String: Bool] = [:]
    @State private var comparing: CompareBatch?
    @State private var request: Set<String>?

    /// The groups without photos that are already gone or waiting to be deleted.
    private var groups: [SimilarGroups.Group] {
        let alive = Set(captures.visibleItems.map(\.id))
        return (found ?? []).compactMap { g in
            var g = g
            g.members = g.members.filter { alive.contains($0.id) }
            return g.members.count >= 2 ? g : nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ToolBarRow(title: page == .groups ? tr("Dọn ảnh") : page == .review ? tr("Duyệt ảnh") : tr("Kiểm tra rồi xoá"),
                       subtitle: nil, leading: page == .groups ? tr("Đóng") : tr("Quay lại"), onLeading: back) {
                if page == .review {
                    Text("\(min(position + 1, cards.count))/\(cards.count)").font(.footnote.monospacedDigit()).foregroundStyle(Palette.dim)
                }
            }
            switch page {
            case .groups: groupsPage
            case .review:
                SwipeReview(cards: cards, position: $position, keep: $keep) { page = .check }
            case .check: checkPage
            }
        }
        .foregroundStyle(Palette.text)
        .background(Palette.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task(id: looseness) {
            // Waits for the slider to settle.
            if found != nil { try? await Task.sleep(nanoseconds: 350_000_000) }
            guard !Task.isCancelled else { return }
            let result = await SimilarGroups.find(items: captures.visibleItems, looseness: looseness) { done, total in
                Task { @MainActor in progress = (done, total) }
            }
            if !Task.isCancelled { found = result }
        }
        .fullScreenCover(item: $comparing) { b in CompareView(items: b.items).environmentObject(captures) }
        .deleteOnce($request, captures: captures) { ok in
            guard ok else { return }
            page = .groups
            cards = []
        }
    }

    private func back() { if page == .groups { dismiss() } else { page = .groups } }

    // MARK: Groups

    @ViewBuilder
    private var groupsPage: some View {
        if found == nil {
            VStack(spacing: 12) {
                Spacer()
                ProgressView(value: Double(progress.0), total: Double(max(progress.1, 1))).tint(theme.accent)
                Text(tr("Đang phân tích ảnh mới %@/%@…", "\(progress.0)", "\(progress.1)")).font(.subheadline).foregroundStyle(Palette.dim)
                Spacer()
            }
            .padding(.horizontal, 40)
        } else {
            let list = groups
            let extra = list.reduce(0) { $0 + $1.members.count - 1 }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(list.isEmpty ? tr("Không còn ảnh nào giống nhau") : tr("Có thể bỏ %@ ảnh", "\(extra)")).font(.title.bold())
                    Text(tr("App gợi ý một ảnh nên giữ trong mỗi nhóm. Chưa xoá gì cho tới khi anh xác nhận."))
                        .font(.subheadline).foregroundStyle(Palette.dim)
                    HStack(spacing: 12) {
                        Text(tr("Gần như y hệt"))
                        Slider(value: $looseness, in: 0.2...0.9, step: 0.1).tint(theme.accent).accessibilityLabel(tr("Độ giống"))
                        Text(tr("Cùng cảnh"))
                    }
                    .font(.footnote).foregroundStyle(Palette.dim)
                    LazyVStack(spacing: 14) { ForEach(list) { groupCard($0) } }
                }
                .padding(16)
            }
            if !list.isEmpty {
                HStack(spacing: 8) {
                    Button(tr("Duyệt tất cả")) { review(list) }.buttonStyle(MainButtonStyle())
                    Button(tr("Giữ ảnh tốt nhất")) { keepBest(list) }.buttonStyle(MainButtonStyle(fill: Palette.panel, text: Palette.text))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
    }

    private func groupCard(_ g: SimilarGroups.Group) -> some View {
        let sorted = g.members.sorted { $0.score > $1.score }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.when.string(from: sorted[0].item.date)).font(.body.weight(.semibold))
                Spacer()
                Text(g.reason).font(.footnote).foregroundStyle(Palette.dim)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(sorted) { m in
                        Thumbnail(item: m.item).frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(alignment: .topLeading) {
                                if m.id == g.best?.id {
                                    Text(tr("Giữ")).font(.caption.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 1)
                                        .foregroundStyle(Palette.ink)
                                        .background(theme.accent, in: RoundedRectangle(cornerRadius: 4)).padding(5)
                                }
                            }
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(m.id == g.best?.id ? theme.accent : .clear, lineWidth: 3))
                    }
                }
                .padding(2)
            }
            HStack(spacing: 8) {
                small(tr("Duyệt")) { review([g]) }
                small(tr("So sánh")) { comparing = CompareBatch(items: sorted.map(\.item)) }
                small(tr("Giữ ảnh tốt nhất")) { keepBest([g]) }
            }
        }
        .padding(14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private static var when: DateFormatter {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateFormat = L10n.language == .vi ? "HH:mm, d MMM" : "MMM d, HH:mm"
        return f
    }

    private func small(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func review(_ list: [SimilarGroups.Group]) {
        cards = ReviewCard.make(list)
        position = 0
        keep = [:]
        page = .review
    }

    private func keepBest(_ list: [SimilarGroups.Group]) {
        cards = ReviewCard.make(list)
        keep = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0.suggestedKeep) })
        page = .check
    }

    // MARK: Check and delete

    private var doomed: Set<String> { Set(cards.filter { keep[$0.id] == false }.map(\.id)) }

    private var checkPage: some View {
        let gone = doomed
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("Giữ %@, xoá %@", "\(cards.count - gone.count)", "\(gone.count)")).font(.title.bold())
                    Text(tr("Chạm vào ảnh để đổi giữa giữ và xoá.")).font(.subheadline).foregroundStyle(Palette.dim)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(cards) { c in
                            let out = gone.contains(c.id)
                            Button { keep[c.id] = out } label: {
                                Thumbnail(item: c.member.item)
                                    .opacity(out ? 0.4 : 1)
                                    .overlay(alignment: .bottomTrailing) {
                                        Text(out ? tr("Xoá") : tr("Giữ")).font(.footnote.weight(.bold))
                                            .padding(.horizontal, 8).padding(.vertical, 2)
                                            .foregroundStyle(Palette.ink)
                                            .background(out ? Palette.danger : Palette.focus, in: RoundedRectangle(cornerRadius: 5)).padding(6)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .accessibilityValue(out ? tr("Xoá") : tr("Giữ"))
                        }
                    }
                }
                .padding(16)
            }
            Button(gone.isEmpty ? tr("Không có gì để xoá") : tr("Xoá %@ ảnh", "\(gone.count)")) { request = gone }
                .buttonStyle(MainButtonStyle(fill: Palette.danger))
                .disabled(gone.isEmpty)
                .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}
