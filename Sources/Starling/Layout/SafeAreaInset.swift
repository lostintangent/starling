extension View {
    /// Shows `inset` along this view's top or bottom edge, as SwiftUI's safe area inset does, and the view in the
    /// rows left, `spacing` apart. A popover inside the view stays in those rows, as a menu stays above a status bar.
    public func safeAreaInset<Inset: View>(edge: VerticalEdge, spacing: Int = 0,
                                           @ViewBuilder content inset: () -> Inset) -> some View {
        SafeAreaInset(edge: edge, spacing: spacing, base: self, inset: inset())
    }
}

struct SafeAreaInset<Base: View, Inset: View>: View, Primitive {
    let edge: VerticalEdge
    let spacing: Int
    let base: Base
    let inset: Inset

    var readsNothing: Bool { !runsAppCode(gathering: base) && !runsAppCode(gathering: inset) }

    func children(into children: inout [ChildView]) {
        children.append(ChildView(identity: [.first], view: base))
        children.append(ChildView(identity: [.second], view: inset))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        let inset = tree.size(of: node.children[1], for: ProposedViewSize(columns: proposal.columns, rows: nil))
        let rows = proposal.rows.map { max(0, $0 - inset.rows - spacing) }
        let base = tree.size(of: node.children[0], for: ProposedViewSize(columns: proposal.columns, rows: rows))
        return Size(columns: max(base.columns, inset.columns), rows: base.rows + spacing + inset.rows)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        let (base, inset) = (node.children[0], node.children[1])
        let insetRows = min(bounds.size.rows,
                            tree.size(of: inset, for: ProposedViewSize(columns: bounds.size.columns, rows: nil)).rows)
        let baseRows = max(0, bounds.size.rows - insetRows - spacing)
        let insetRow = edge == .bottom ? bounds.maxRow - insetRows : bounds.minRow
        let baseRow = edge == .bottom ? bounds.minRow : bounds.minRow + insetRows + spacing
        let area = Rect(column: bounds.minColumn, row: baseRow, columns: bounds.size.columns, rows: baseRows)
        let isMoved = base.isPlaced && base.frame != area
        tree.place(base, in: area)
        tree.place(inset, in: Rect(column: bounds.minColumn, row: insetRow, columns: bounds.size.columns, rows: insetRows))
        // A panel floating inside fits the rows the inset leaves, which can change though its anchor stays put.
        guard isMoved else { return }
        for panel in tree.floatingNodes {
            guard let popover = panel.parent, tree.isNode(popover, inside: base),
                  let floating = popover.primitive as? any Floating else { continue }
            floating.placePanelAgain(of: popover, tree: tree)
        }
    }
}

@MainActor protocol SafeAreaInsetting {}

extension SafeAreaInset: SafeAreaInsetting {}

extension ViewTree {
    /// The room a panel floating from `node` stays in: the screen, less what each safe area inset around it takes.
    func safeArea(around node: Node) -> Rect {
        var area = buffer.bounds
        var child = node
        while let parent = child.parent {
            if parent.primitive is any SafeAreaInsetting, child.identity == [.first] {
                area = area.intersection(child.frame)
            }
            child = parent
        }
        return area
    }

    /// Whether `node` is `ancestor` or inside it.
    func isNode(_ node: Node, inside ancestor: Node) -> Bool {
        var current: Node? = node
        while let next = current {
            if next === ancestor { return true }
            current = next.parent
        }
        return false
    }
}
