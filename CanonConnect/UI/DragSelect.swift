import SwiftUI

/// Swipe across thumbnails to select several, as in the Photos app: in select mode, a drag that
/// starts sideways selects (or, if it starts on a selected photo, deselects) every photo between
/// the first and the current one, in grid order. An upward or downward drag still scrolls.
///
/// Cells report their frames with `.dragSelectCell(id)`; the container that holds all of them
/// (inside the ScrollView) gets `.dragSelect(...)`.
struct DragSelectFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private let dragSelectSpace = "dragSelect"

extension View {
    func dragSelectCell(_ id: String) -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: DragSelectFrames.self, value: [id: g.frame(in: .named(dragSelectSpace))])
        })
    }

    /// - Parameters:
    ///   - enabled: true in select mode.
    ///   - order: ids of the cells on screen, in reading order.
    func dragSelect(enabled: Bool, order: [String], selection: Binding<Set<String>>) -> some View {
        modifier(DragSelectModifier(enabled: enabled, order: order, selection: selection))
    }
}

private struct DragSelectModifier: ViewModifier {
    let enabled: Bool
    let order: [String]
    @Binding var selection: Set<String>

    @State private var frames: [String: CGRect] = [:]
    /// Set once a drag has been judged sideways; nil while undecided or for a scroll.
    @State private var session: (start: Int, base: Set<String>, adding: Bool)?
    @State private var decided = false

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: dragSelectSpace)
            .onPreferenceChange(DragSelectFrames.self) { frames = $0 }
            .simultaneousGesture(enabled ? drag : nil)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named(dragSelectSpace))
            .onChanged { value in
                if !decided {
                    decided = true
                    let t = value.translation
                    guard abs(t.width) > abs(t.height),
                          let id = cell(at: value.startLocation),
                          let start = order.firstIndex(of: id) else { return }
                    session = (start, selection, !selection.contains(id))
                }
                guard let s = session, let id = cell(at: value.location),
                      let current = order.firstIndex(of: id) else { return }
                let range = Set(order[min(s.start, current)...max(s.start, current)])
                selection = s.adding ? s.base.union(range) : s.base.subtracting(range)
            }
            .onEnded { _ in
                session = nil
                decided = false
            }
    }

    private func cell(at point: CGPoint) -> String? {
        frames.first { $0.value.contains(point) }?.key
    }
}
