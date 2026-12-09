extension View {
    /// A panel attached to this view's top or bottom edge that floats over the views around it, as a mention menu
    /// floats over a transcript. Its leading edge lines up with this view's, so padding in the panel moves it along,
    /// and it moves to the other edge when `arrowEdge`'s side has too little room and the other has more. It draws
    /// over everything and takes clicks first, while the keyboard stays where it is.
    public func popover<Panel: View>(isPresented: Bool, arrowEdge: VerticalEdge = .top,
                                     @ViewBuilder content: () -> Panel) -> some View {
        Popover(isPresented: isPresented, arrowEdge: arrowEdge, anchor: self, panel: content())
    }
}

struct Popover<Anchor: View, Panel: View>: View, Primitive {
    let isPresented: Bool
    let arrowEdge: VerticalEdge
    let anchor: Anchor
    let panel: Panel

    func children(into children: inout [ChildView]) {
        collect(anchor, at: [.first], into: &children)
        if isPresented { children.append(ChildView(identity: [.second], view: panel)) }
    }

    private func split(_ node: Node) -> (anchor: [Node], panel: Node?) {
        (node.children.filter { $0.identity.first == .first }, node.children.first { $0.identity == [.second] })
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        let anchor = split(node).anchor
        if anchor.count == 1 { return tree.size(of: anchor[0], for: proposal) }
        return Stack.sizes(of: anchor, axis: .vertical, spacing: 0, for: proposal, in: tree).size
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        let (anchor, panel) = split(node)
        if anchor.count == 1 {
            tree.place(anchor[0], in: bounds)
        } else {
            Stack.place(anchor, axis: .vertical, spacing: 0, alignment: .topLeading, in: bounds, tree: tree)
        }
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
