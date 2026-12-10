extension View {
    /// A pane `width` columns wide that slides in from `edge` over this view while `isPresented`, and this view dims to
    /// 45% of its color while the pane is out. It slides in over 180 ms and out over 140 ms, or appears at once under
    /// reduced motion. A click on the dimmed view sets `isPresented` to false, and when it lands on a text editor, the
    /// editor takes it too.
    public func drawer<Drawer: View>(isPresented: Binding<Bool>, edge: HorizontalEdge = .leading, width: Int,
                                     @ViewBuilder content: @escaping @MainActor () -> Drawer) -> some View {
        DrawerView(isPresented: isPresented.wrappedValue, edge: edge, width: width,
                   onDismiss: { isPresented.wrappedValue = false }, base: self, drawer: content)
    }
}

struct DrawerView<Base: View, Drawer: View>: View, Primitive, InputHandler {
    var isHitTestable: Bool { true }
    let isPresented: Bool
    let edge: HorizontalEdge
    let width: Int
    let onDismiss: @MainActor () -> Void
    let base: Base
    /// The pane, which is only made while any of it shows.
    let drawer: @MainActor () -> Drawer

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        let target = isPresented ? 1.0 : 0.0
        // A drawer that's open when it first appears is simply open.
        let state = node.cache as? Showing ?? Showing(at: target, in: .milliseconds(180), out: .milliseconds(140))
        node.cache = state
        let shown = state.update(to: target, for: node, in: tree)
        children.append(ChildView(identity: [.first], view: Inherit(.dimmed(by: shown), content: base)))
        // The pane is opaque, so what's under it never shows through its blanks.
        if shown > 0 {
            children.append(ChildView(identity: [.second], view: BackgroundColor(color: .default, content: drawer())))
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        node.children.first.map { tree.size(of: $0, for: proposal) } ?? .zero
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        guard let base = node.children.first else { return }
        tree.place(base, in: bounds)
        let shown = (node.cache as? Showing)?.shown ?? 0
        // The pane moves in whole columns.
        let visible = Int((Double(width) * shown).rounded())
        let column = edge == .leading ? bounds.minColumn - width + visible : bounds.maxColumn - visible
        for pane in node.children.dropFirst() {
            tree.place(pane, in: Rect(column: column, row: bounds.minRow, columns: width, rows: bounds.size.rows))
        }
    }

    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard isPresented, case .press = mouse.action else { return .ignored }
        let pane = node.children.dropFirst().first?.frame
        guard pane.map({ !$0.contains(mouse.position) }) ?? true else { return .ignored }
        onDismiss()
        if let base = node.children.first { tree.passClickToField(mouse, in: base) }
        return .handled
    }
}

/// Where something that comes and goes is between gone, 0, and shown, 1, and where it's going: a drawer, or the dim
/// under a panel. It eases out on its way in and in on its way out.
@MainActor
final class Showing {
    private(set) var target: Double
    private var start: Double
    private var startTime = Duration.zero
    private let durationIn: Duration
    private let durationOut: Duration
    var shown: Double

    init(at target: Double, in durationIn: Duration, out durationOut: Duration) {
        self.target = target
        start = target
        shown = target
        self.durationIn = durationIn
        self.durationOut = durationOut
    }

    /// Heads for `target` from wherever it is, and returns where it is now, asking for the next frame while it moves.
    /// It's there at once while motion is paused or reduced.
    func update(to target: Double, for node: Node, in tree: ViewTree) -> Double {
        let time = tree.time
        if self.target != target {
            start = shown
            startTime = time
            self.target = target
        }
        shown = tree.isMotionPaused ? target : progress(at: time)
        if shown != target { tree.requestFrame(for: node) }
        return shown
    }

    private func progress(at time: Duration) -> Double {
        let opening = target > start
        let elapsed = min(1, max(0, (time - startTime) / (opening ? durationIn : durationOut)))
        let eased = opening ? 1 - pow3(1 - elapsed) : pow3(elapsed)
        return elapsed >= 1 ? target : start + (target - start) * eased
    }

    private func pow3(_ value: Double) -> Double { value * value * value }
}
