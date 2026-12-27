import SwiftUI
import EOSCore

/// One photo of a group of similar ones, with what it does well or badly in plain words.
struct ReviewCard: Identifiable {
    let member: SimilarGroups.Scored
    let suggestedKeep: Bool
    let reason: String
    /// Sharpness against the sharpest photo of the group, 0...1.
    let sharp: Double
    var id: String { member.id }

    static func make(_ groups: [SimilarGroups.Group]) -> [ReviewCard] {
        groups.flatMap { g -> [ReviewCard] in
            let top = max(g.members.map(\.sharpness).max() ?? 1, 1e-9)
            return g.members.sorted { $0.score > $1.score }.map { m in
                let best = m.id == g.best?.id, sharp = m.sharpness / top
                let reason = best ? g.reason : sharp < 0.55 ? tr("Mờ hơn ảnh tốt nhất")
                    : m.exposure < 0.55 ? tr("Ánh sáng kém hơn") : tr("Gần bằng ảnh tốt nhất")
                return ReviewCard(member: m, suggestedKeep: best, reason: reason, sharp: sharp)
            }
        }
    }
}

/// Goes through the photos one at a time: right or Keep, left or Remove, with Undo. Nothing is
/// deleted here; the check screen comes after the last photo.
struct SwipeReview: View {
    let cards: [ReviewCard]
    @Binding var position: Int
    @Binding var keep: [String: Bool]
    let finished: () -> Void
    @State private var drag: CGSize = .zero
    @State private var flying = false

    var body: some View {
        VStack(spacing: 14) {
            if cards.indices.contains(position) {
                let card = cards[position]
                ProgressView(value: Double(position), total: Double(max(cards.count, 1))).tint(Palette.text)
                CardFace(card: card)
                    .overlay(alignment: .topLeading) { stamp(tr("Giữ"), Palette.focus, drag.width) }
                    .overlay(alignment: .topTrailing) { stamp(tr("Xoá"), Palette.danger, -drag.width) }
                    .offset(x: drag.width, y: drag.height * 0.2)
                    .rotationEffect(.degrees(Double(drag.width / 24)))
                    .gesture(DragGesture()
                        .onChanged { v in if !flying { drag = v.translation } }
                        .onEnded { v in
                            if v.translation.width > 100 { decide(true) } else if v.translation.width < -100 { decide(false) } else {
                                withAnimation(.spring(response: 0.3)) { drag = .zero }
                            }
                        })
                HStack(spacing: 10) {
                    button(tr("Xoá"), Palette.danger) { decide(false) }
                    button(tr("Hoàn tác"), Palette.text) { undo() }.disabled(position == 0).opacity(position == 0 ? 0.4 : 1)
                    button(tr("Giữ"), Palette.focus) { decide(true) }
                }
                Text(tr("Vuốt phải để giữ, vuốt trái để bỏ.")).font(.footnote).foregroundStyle(Palette.dim)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
        .frame(maxHeight: .infinity)
    }

    private func button(_ title: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 60)
                .foregroundStyle(color)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func stamp(_ text: String, _ color: Color, _ amount: CGFloat) -> some View {
        Text(text).font(.title3.bold())
            .padding(.horizontal, 14).padding(.vertical, 6)
            .foregroundStyle(Palette.ink)
            .background(color, in: RoundedRectangle(cornerRadius: 10))
            .padding(16)
            .opacity(Double(min(1, max(0, amount / 80))))
    }

    private func decide(_ yes: Bool) {
        guard !flying, cards.indices.contains(position) else { return }
        flying = true
        let id = cards[position].id
        withAnimation(.easeIn(duration: 0.18)) { drag = CGSize(width: yes ? 700 : -700, height: drag.height) }
        Task {
            try? await Task.sleep(nanoseconds: 190_000_000)
            keep[id] = yes
            drag = .zero
            flying = false
            if position + 1 < cards.count { position += 1 } else { finished() }
        }
    }

    private func undo() {
        guard position > 0, !flying else { return }
        position -= 1
        keep[cards[position].id] = nil
    }
}

private struct CardFace: View {
    let card: ReviewCard
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color.black
                if let image { Image(uiImage: image).resizable().scaledToFit() } else { ProgressView().tint(.white) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 4) {
                Text(card.suggestedKeep ? tr("Nên giữ") : tr("Có thể bỏ")).font(.title3.bold())
                    .foregroundStyle(card.suggestedKeep ? Palette.focus : Palette.text)
                Text(card.reason).font(.subheadline).foregroundStyle(Palette.dim)
                HStack(spacing: 12) {
                    bar(tr("Nét"), card.sharp)
                    bar(tr("Ánh sáng"), card.member.exposure)
                    if let f = card.member.face { bar(tr("Khuôn mặt"), f) }
                }
                .padding(.top, 10)
            }
            .padding(16)
        }
        .background(Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .task(id: card.id) {
            image = nil
            image = await Thumbnail.image(for: card.member.item, maxPixel: 1600)
        }
    }

    private func bar(_ name: String, _ v: Double) -> some View {
        let x = min(1, max(0, v))
        return VStack(spacing: 5) {
            HStack {
                Text(name).foregroundStyle(Palette.dim).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Text("\(Int((x * 100).rounded()))").fontWeight(.semibold)
            }
            .font(.footnote)
            ProgressView(value: x).tint(Palette.text)
        }
    }
}
