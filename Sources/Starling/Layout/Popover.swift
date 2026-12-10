extension View {
    /// A panel attached to this view's top or bottom edge that floats over the views around it while `isPresented`,
    /// as a menu does. Its leading edge lines up with this view's, so padding in the panel moves it along, and it
    /// moves to the other edge when `arrowEdge`'s side has too little room and the other has more. It draws over
    /// everything and takes clicks first, while the keyboard stays where it is.
    ///
    /// A press outside the panel and this view sets `isPresented` to false, as a menu closes when you click away. The
    /// press goes on only to a text field under it, which takes it as a click, or to another view with a popover that
    /// a press outside closes, so a click on another chip switches to its panel. A press on this view goes to it as
    /// usual, so the view's own tap can close the panel.
    public func popover<Panel: View>(isPresented: Binding<Bool>, arrowEdge: VerticalEdge = .top,
                                     @ViewBuilder content: () -> Panel) -> some View {
        Popover(arrowEdge: arrowEdge, onDismiss: { isPresented.wrappedValue = false }, anchor: self,
                panel: isPresented.wrappedValue ? content() : nil)
    }

    /// A panel as above that shows while `isPresented`, which the app's model decides, as a mention menu follows the
    /// caret. A press outside it goes where it lands, and leaves the panel to the model.
    public func popover<Panel: View>(isPresented: Bool, arrowEdge: VerticalEdge = .top,
                                     @ViewBuilder content: () -> Panel) -> some View {
        Popover(arrowEdge: arrowEdge, onDismiss: nil, anchor: self, panel: isPresented ? content() : nil)
    }
}

struct Popover<Anchor: View, Panel: View>: View, Primitive, Dismissible {
    let arrowEdge: VerticalEdge
    let onDismiss: (@MainActor () -> Void)?
    let anchor: Anchor
    /// The panel, which is only made while it's presented.
    let panel: Panel?

    var isPresented: Bool { panel != nil }
    // Whether it's presented was read where it was made.
    var readsNothing: Bool { !runsAppCode(gathering: anchor) && !(panel.map { runsAppCode(gathering: $0) } ?? false) }

    // Only a popover that a press outside closes is one a press looks for.
    func mount(_ node: Node, in tree: ViewTree) { if onDismiss != nil { tree.dismissibles.insert(node.id) } }
    func unmount(_ node: Node, from tree: ViewTree) { tree.dismissibles.remove(node.id) }

    func children(into children: inout [ChildView]) {
        collect(anchor, at: [.first], into: &children)
        if let panel { children.append(ChildView(identity: [.second], view: panel)) }
    }

    /// The anchor's nodes and the panel's, which comes last while it's presented.
    private func split(_ node: Node) -> (anchor: ArraySlice<Node>, panel: Node?) {
        guard let last = node.children.last, last.identity == [.second] else { return (node.children[...], nil) }
        return (node.children.dropLast(), last)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Stack.size(ofContent: split(node).anchor, for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        let (anchor, panel) = split(node)
        Stack.place(content: anchor, in: bounds, tree: tree)
        guard let panel else { return }
        tree.float(panel)
        let screen = tree.buffer.bounds
        let columns = max(0, screen.maxColumn - bounds.minColumn)
        func room(_ edge: VerticalEdge) -> Int {
            max(0, edge == .top ? bounds.minRow - screen.minRow : screen.maxRow - bounds.maxRow)
        }
        let other: VerticalEdge = arrowEdge == .top ? .bottom : .top
        let wanted = tree.size(of: panel, for: ProposedViewSize(columns: columns, rows: nil)).rows
        let edge = wanted > room(arrowEdge) && room(other) > room(arrowEdge) ? other : arrowEdge
        var size = tree.size(of: panel, for: ProposedViewSize(columns: columns, rows: room(edge)))
        size = Size(columns: min(size.columns, screen.size.columns), rows: min(size.rows, room(edge)))
        let column = min(bounds.minColumn, max(0, screen.maxColumn - size.columns))
        let row = edge == .top ? bounds.minRow - size.rows : bounds.maxRow
        tree.place(panel, in: Rect(column: column, row: row, columns: size.columns, rows: size.rows))
    }
}

/// A popover, which a press outside closes when it has `onDismiss`.
@MainActor
protocol Dismissible {
    var isPresented: Bool { get }
    var onDismiss: (@MainActor () -> Void)? { get }
}

extension ViewTree {
    /// Closes each presented popover that `mouse`, a press, lands outside of, and returns whether any closed, in
    /// which case the press goes on only to a text field or to another popover's anchor under it.
    func dismissPopovers(for mouse: Mouse) -> Bool {
        var dismissed = false
        for id in dismissibles.sorted() {
            guard let node = nodes[id], let popover = node.primitive as? any Dismissible, popover.isPresented,
                  let dismiss = popover.onDismiss,
                  !node.children.contains(where: { $0.isPlaced && $0.frame.contains(mouse.position) }) else { continue }
            dismiss()
            dismissed = true
        }
        return dismissed
    }

    /// Whether a press at `point` that closed a popover still reaches `hit`: a text field, or the anchor of a popover
    /// that a press outside it closes, wherever the view that takes the press is around it.
    func takesPressPastPopover(_ hit: Node?, at point: Point) -> Bool {
        var current = hit
        while let next = current {
            if next.view is TextEditor { return true }
            current = next.parent
        }
        for id in dismissibles {
            guard let node = nodes[id], (node.primitive as? any Dismissible)?.onDismiss != nil else { continue }
            if node.children.contains(where: { $0.identity.first == .first && $0.isPlaced && $0.frame.contains(point) }) {
                return true
            }
        }
        return false
    }
}
