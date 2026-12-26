import SwiftUI
import EOSCore

/// Reviews similar photos one at a time, like a dating app: swipe right (or tap the heart) to
/// keep, left (or tap the cross) to remove. Each group starts with its best photo, and every
/// card says what the photo does best in its group and what the app suggests. Nothing is
/// deleted until the summary at the end, where the photos marked for removal can be deleted.
struct SwipeReviewView: View {
    let groups: [SimilarGroups.Group]
    var onFinish: () -> Void = {}
    @EnvironmentObject var captures: CaptureCoordinator
    @Environment(\.dismiss) private var dismiss

    struct Card: Identifiable {
        let member: SimilarGroups.Scored
        let groupIndex: Int
        let position: Int
        let groupSize: Int
        let badges: [String]
        let suggestedKeep: Bool
        var id: String { member.id }
    }

    @State private var cards: [Card]
    @State private var index = 0
    @State private var keep: [String: Bool] = [:]
    @State private var drag: CGSize = .zero
    @State private var animating = false
    @State private var confirmDelete = false
    @State private var deleting = false

    init(groups: [SimilarGroups.Group], onFinish: @escaping () -> Void = {}) {
        self.groups = groups
        self.onFinish = onFinish
        var list: [Card] = []
        for (gi, g) in groups.enumerated() {
            let sorted = g.members.sorted { $0.score > $1.score }
            for (i, m) in sorted.enumerated() {
                list.append(Card(member: m, groupIndex: gi, position: i + 1, groupSize: sorted.count,
                                 badges: g.badges(m), suggestedKeep: m.id == g.best?.id))
            }
        }
        _cards = State(initialValue: list)
    }

    private var toRemove: [CapturedItem] { cards.filter { keep[$0.id] == false }.map(\.member.item) }

    /// Groups where every photo is marked for removal.
    private var emptiedGroups: Int {
        (0..<groups.count).filter { gi in
            let inGroup = cards.filter { $0.groupIndex == gi }
            return !inGroup.isEmpty && inGroup.allSatisfy { keep[$0.id] == false }
        }.count
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if index < cards.count {
                    let card = cards[index]
                    Text(tr("Nhóm %@/%@ · ảnh %@/%@", "\(card.groupIndex + 1)", "\(groups.count)", "\(card.position)", "\(card.groupSize)"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    ZStack {
                        if index + 1 < cards.count {
                            SwipeCardView(card: cards[index + 1])
                                .scaleEffect(0.94)
                                .opacity(0.6)
                        }
                        SwipeCardView(card: card)
                            .overlay(alignment: .topLeading) { stamp(tr("GIỮ"), .green, visible: drag.width > 30) }
                            .overlay(alignment: .topTrailing) { stamp(tr("BỎ"), .red, visible: drag.width < -30) }
                            .offset(x: drag.width, y: drag.height * 0.3)
                            .rotationEffect(.degrees(Double(drag.width / 22)))
                            .gesture(DragGesture()
                                .onChanged { v in if !animating { drag = v.translation } }
                                .onEnded { v in
                                    if v.translation.width > 110 { decide(true) }
                                    else if v.translation.width < -110 { decide(false) }
                                    else { withAnimation(.spring(response: 0.3)) { drag = .zero } }
                                })
                    }
                    .padding(.horizontal)
                    HStack(spacing: 36) {
                        roundButton("xmark", .red) { decide(false) }
                        roundButton("arrow.uturn.backward", .gray) { undo() }
                            .disabled(index == 0)
                        roundButton("heart.fill", .green) { decide(true) }
                    }
                    Text(tr("Vuốt phải để giữ, vuốt trái để bỏ. Chưa xoá gì cho tới bước cuối."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    summary
                }
            }
            .padding(.vertical)
            .navigationTitle(tr("Duyệt ảnh giống nhau"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Xong")) { onFinish(); dismiss() } }
        }
    }

    private var summary: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle").font(.system(size: 48)).foregroundStyle(.green)
            Text(tr("Giữ %@ ảnh, bỏ %@ ảnh.", "\(cards.count - toRemove.count)", "\(toRemove.count)")).font(.headline)
            if emptiedGroups > 0 {
                Text(tr("%@ nhóm sẽ không còn ảnh nào.", "\(emptiedGroups)"))
                    .font(.caption).foregroundStyle(.orange)
            }
            if !toRemove.isEmpty {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label(tr("Xoá %@ ảnh đã bỏ", "\(toRemove.count)"), systemImage: "trash")
                }
                .buttonStyle(.borderedProminent)
                .disabled(deleting)
            }
            Button(tr("Duyệt lại")) {
                keep = [:]
                index = 0
            }
            if deleting { ProgressView() }
            Spacer()
        }
        .padding()
        .confirmationDialog(tr("Xoá %@ ảnh đã bỏ?", "\(toRemove.count)"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(tr("Xoá %@ ảnh đã bỏ", "\(toRemove.count)"), role: .destructive) { deleteRemoved() }
            Button(tr("Huỷ"), role: .cancel) {}
        } message: {
            Text(tr("Ảnh đã lưu trong Ảnh của iPhone sẽ vào mục Đã xoá gần đây; ảnh trên thẻ nhớ vẫn còn."))
        }
    }

    private func decide(_ keepIt: Bool) {
        guard index < cards.count, !animating else { return }
        animating = true
        let id = cards[index].id
        withAnimation(.easeIn(duration: 0.2)) {
            drag = CGSize(width: keepIt ? 700 : -700, height: drag.height)
        }
        Task {
            try? await Task.sleep(nanoseconds: 210_000_000)
            keep[id] = keepIt
            index += 1
            drag = .zero
            animating = false
        }
    }

    private func undo() {
        guard index > 0, !animating else { return }
        index -= 1
        keep[cards[index].id] = nil
        drag = .zero
    }

    private func deleteRemoved() {
        let ids = Set(toRemove.map(\.id))
        deleting = true
        Task {
            await captures.deleteItems(ids)
            deleting = false
            onFinish()
            dismiss()
        }
    }

    private func stamp(_ text: String, _ color: Color, visible: Bool) -> some View {
        Text(text)
            .font(.title.bold())
            .foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(color, lineWidth: 3))
            .rotationEffect(.degrees(color == .green ? -12 : 12))
            .padding(24)
            .opacity(visible ? 1 : 0)
    }

    private func roundButton(_ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title2.bold())
                .foregroundStyle(color)
                .frame(width: 60, height: 60)
                .background(Circle().fill(Color(.secondarySystemBackground)))
        }
    }
}

private struct SwipeCardView: View {
    let card: SwipeReviewView.Card
    @EnvironmentObject var captures: CaptureCoordinator
    @State private var image: UIImage?
    @State private var exif: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 16).fill(Color.black)
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(card.badges, id: \.self) { b in
                        Text(b).font(.caption2.bold())
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.accentColor, in: Capsule()).foregroundStyle(.white)
                    }
                }
                Text(card.suggestedKeep ? tr("Gợi ý: giữ") : tr("Gợi ý: có thể bỏ"))
                    .font(.caption.bold()).foregroundStyle(card.suggestedKeep ? .green : .orange)
                Text(tr("Nét %@ · Ánh sáng %@ · Điểm %@",
                        String(format: "%.0f", relativeSharpness * 100),
                        String(format: "%.0f", card.member.exposure * 100),
                        String(format: "%.0f", card.member.score * 100)))
                    .font(.caption2).foregroundStyle(.white.opacity(0.85))
                if let exif { ExifBadge(text: exif, compact: false) }
            }
            .padding(12)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(radius: 6)
        .task(id: card.id) {
            image = await Thumbnail.image(for: card.member.item, maxPixel: 1600)
            exif = await captures.exifLine(for: card.member.item, fetch: false)
        }
    }

    /// Sharpness shown on a 0...100 scale against a typical sharp photo.
    private var relativeSharpness: Double { min(1, card.member.sharpness / 400) }
}
