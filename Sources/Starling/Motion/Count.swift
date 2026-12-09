/// A number that ticks through the values between when it changes, a step every 40 ms, then flashes from the
/// terminal's ink back to its own color over 400 ms, as a count in the top bar or the channel list does. A big
/// change takes at most six steps. With reduced motion, or while motion is paused, it simply changes.
///
///     Count(needsYou) { Text("? \($0)").bold().foregroundStyle(amber) }
public struct Count<Label: View>: View, Primitive {
    public var body: Never { fatalError() }

    let value: Int
    let label: @MainActor (Int) -> Label

    public init(_ value: Int, @ViewBuilder label: @escaping @MainActor (Int) -> Label) {
        self.value = value
        self.label = label
    }

    func children(of node: Node, into children: inout [ChildView]) {
        let tree = ViewTree.current
        let time = tree?.time ?? .zero
        // A count that's just appeared shows its value.
        let state = node.cache as? CountState ?? CountState(value: value, at: time)
        node.cache = state
        if state.target != value {
            state.from = state.shown(at: time).value
            state.target = value
            state.changed = time
        }
        var (shown, flash) = state.shown(at: time)
        if tree?.isMotionPaused ?? true {
            (shown, flash) = (value, 0)
        } else if time < state.settles {
            tree?.requestFrame(for: node)
        }
        state.flash = flash
        collect(label(shown), at: [], into: &children)
    }

    func inherit(_ inherited: inout Inherited, from node: Node) {
        inherited.flash = max(inherited.flash, (node.cache as? CountState)?.flash ?? 0)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        node.contentSize(for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) { node.placeContent(in: bounds, tree: tree) }
    func drawsDifferently(from old: any View) -> Bool { false }
}

/// Where a count is in its change: the value it left, the one it's going to, and when it changed.
final class CountState {
    static let step = Duration.milliseconds(40)
    static let flash = Duration.milliseconds(400)
    /// The most steps a change takes.
    static let steps = 6

    var from: Int
    var target: Int
    var changed: Duration
    var flash = 0.0

    init(value: Int, at time: Duration) {
        from = value
        target = value
        // Long enough ago that nothing moves.
        changed = time - .seconds(10)
    }

    private var stepCount: Int { min(abs(target - from), Self.steps) }

    /// When the last step shows, which the flash starts from.
    private var landed: Duration { changed + Self.step * max(0, stepCount - 1) }

    /// When the count stops moving.
    var settles: Duration { from == target ? changed : landed + Self.flash }

    /// The value shown at `time`, and how far its ink is toward the terminal's.
    func shown(at time: Duration) -> (value: Int, flash: Double) {
        guard from != target, time < settles else { return (target, 0) }
        guard time >= landed else {
            let step = min(stepCount, Int((time - changed) / Self.step) + 1)
            return (from + (target - from) * step / stepCount, 1)
        }
        return (target, 1 - (time - landed) / Self.flash)
    }
}
