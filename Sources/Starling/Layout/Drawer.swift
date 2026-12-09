extension View {
    /// A pane `width` columns wide that slides in from `edge` over this view, which dims to 45% of its color while
    /// the pane is out. It slides in over 180 ms and out over 140 ms, or appears at once under reduced motion. A click
    /// on the dimmed view calls `onDismiss`.
    public func drawer<Drawer: View>(isPresented: Bool, edge: HorizontalEdge = .leading, width: Int,
                                     onDismiss: (@MainActor () -> Void)? = nil,
                                     @ViewBuilder content: () -> Drawer) -> some View {
        DrawerView(isPresented: isPresented, edge: edge, width: width, onDismiss: onDismiss, base: self,
                   drawer: content())
    }
}

struct DrawerView<Base: View, Drawer: View>: View, Primitive, InputHandler {
    var isHitTestable: Bool { true }
    let isPresented: Bool
    let edge: HorizontalEdge
    let width: Int
    let onDismiss: (@MainActor () -> Void)?
    let base: Base
    let drawer: Drawer

    /// How much of its color what's under an open drawer keeps.
    static var dimmed: Double { 0.45 }

    func children(of node: Node, into children: inout [ChildView]) {
        let time = ViewTree.current?.time ?? .zero
        let target = isPresented ? 1.0 : 0.0
        // A drawer that's open when it first appears is simply open.
        let state = node.cache as? DrawerState ?? DrawerState(at: target)
        node.cache = state
        if state.target != target { state.move(to: target, at: time) }
        var shown = state.progress(at: time)
        if ViewTree.current?.isMotionPaused ?? true { shown = target }
        if shown != target, let tree = ViewTree.current { tree.requestFrame(for: node) }
        state.shown = shown
        // Text dims as the pane slides, and images dim in one step as it starts, so each is sent once dimmed rather
        // than once for every frame of the slide.
        children.append(ChildView(identity: [.first],
                                  view: Faded(opacity: 1 - (1 - Self.dimmed) * shown, imageOpacity: shown > 0 ? Self.dimmed : 1,
                                              isInert: shown > 0, content: base)))
        // The pane is opaque, so what's under it never shows through its blanks.
        if shown > 0 { children.append(ChildView(identity: [.second], view: BackgroundColor(color: .default, content: drawer))) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        node.children.first.map { tree.size(of: $0, for: proposal) } ?? .zero
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        guard let base = node.children.first else { return }
        tree.place(base, in: bounds)
        let shown = (node.cache as? DrawerState)?.shown ?? 0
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
        onDismiss?()
        return .handled
    }
}

/// Where a drawer is between closed, 0, and open, 1, and where it's going.
final class DrawerState {
    private(set) var target: Double
    private var start: Double
    private var startTime = Duration.zero
    var shown: Double

    init(at target: Double) {
        self.target = target
        start = target
        shown = target
    }

    func move(to target: Double, at time: Duration) {
        start = shown
        startTime = time
        self.target = target
    }

    /// In over 180 ms easing out, and out over 140 ms easing in, each from wherever the drawer was.
    func progress(at time: Duration) -> Double {
        let opening = target > start
        let duration = opening ? Duration.milliseconds(180) : .milliseconds(140)
        let elapsed = min(1, max(0, (time - startTime) / duration))
        let eased = opening ? 1 - pow3(1 - elapsed) : pow3(elapsed)
        return elapsed >= 1 ? target : start + (target - start) * eased
    }

    private func pow3(_ value: Double) -> Double { value * value * value }
}
