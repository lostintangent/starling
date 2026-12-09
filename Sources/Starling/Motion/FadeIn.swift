import Foundation

extension View {
    /// Fades the view in from the terminal's background to its own colors over 240 ms, easing out, from `date`, the
    /// moment it arrived, as a new message's row does. A view that comes into view long after it arrived appears
    /// whole, and one built again partway through carries on. Its images step through 25, 50, 75 and 100%. With
    /// reduced motion, or while motion is paused, it appears at once.
    public func fadesIn(from date: Date) -> some View {
        FadeIn(start: date.timeIntervalSince1970, content: self)
    }
}

struct FadeIn<Content: View>: View, TransparentModifier {
    /// When the fade starts, in seconds since 1970.
    let start: Double
    let content: Content

    static var duration: Double { 0.24 }

    func children(of node: Node, into children: inout [ChildView]) {
        let state = node.cache as? FadeState ?? FadeState()
        node.cache = state
        state.shown = 1
        if let tree = ViewTree.current, !tree.isMotionPaused {
            let now = tree.wallClockAtZero + tree.time / .seconds(1)
            // A date ahead of the clock, as from a clock that disagrees, starts the fade when the view first shows.
            if state.start == nil { state.start = min(start, now) }
            let progress = min(1, max(0, (now - state.start!) / Self.duration))
            // Ease-out cubic.
            state.shown = 1 - pow(1 - progress, 3)
            if progress < 1 { tree.requestFrame(for: node) }
        }
        collect(content, at: [], into: &children)
    }

    func inherit(_ inherited: inout Inherited, from node: Node) {
        let shown = (node.cache as? FadeState)?.shown ?? 1
        inherited.opacity *= shown
        inherited.imageOpacity *= max(0.25, (shown * 4).rounded(.up) / 4)
    }
}

final class FadeState {
    /// When the fade started, in seconds since 1970, once the view has shown.
    var start: Double?
    var shown = 1.0
}
