/// Rows of text in a table drawn in light box-drawing lines in `rule`, its first row the header in bold. Each column
/// is as wide as its widest cell, or narrower in proportion when they don't all fit, with its cells wrapped to it.
public struct Table: View, Primitive, @MainActor Equatable {
    var isHitTestable: Bool { true }
    var readsNothing: Bool { true }
    let rows: [[Text]]
    let rule: Color

    public init(_ rows: [[Text]], rule: Color) {
        self.rows = rows
        self.rule = rule
    }

    public var body: Never { fatalError() }

    private var columnCount: Int { rows.map(\.count).max() ?? 0 }

    func children(into children: inout [ChildView]) {
        for (row, cells) in rows.enumerated() {
            for column in 0..<columnCount {
                let text = column < cells.count ? cells[column] : Text("")
                children.append(ChildView(identity: [.index(row), .index(column)],
                                          view: row == 0 ? text.bold() : text))
            }
        }
    }

    /// Each column's width, from its cells' widths and the columns the table has.
    private func widths(of node: Node, available: Int?, in tree: ViewTree) -> [Int] {
        let columns = columnCount
        guard columns > 0 else { return [] }
        var widths = [Int](repeating: 0, count: columns)
        for (index, child) in node.children.enumerated() {
            let size = tree.size(of: child, for: ProposedViewSize(columns: nil, rows: nil))
            widths[index % columns] = max(widths[index % columns], size.columns)
        }
        // Each column has a space on either side and a line after it, and the table has a line before.
        let frame = 1 + 3 * columns
        guard let available, widths.reduce(frame, +) > available else { return widths }
        let room = max(columns, available - frame), total = max(1, widths.reduce(0, +))
        return widths.map { max(1, $0 * room / total) }
    }

    private func heights(of node: Node, widths: [Int], in tree: ViewTree) -> [Int] {
        let columns = widths.count
        var heights = [Int](repeating: 1, count: rows.count)
        for (index, child) in node.children.enumerated() {
            let size = tree.size(of: child, for: ProposedViewSize(columns: widths[index % columns], rows: nil))
            heights[index / columns] = max(heights[index / columns], size.rows)
        }
        return heights
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        let widths = widths(of: node, available: proposal.columns, in: tree)
        guard !widths.isEmpty else { return .zero }
        let heights = heights(of: node, widths: widths, in: tree)
        // Lines above, below and between the header and the body.
        return Size(columns: 1 + widths.reduce(0) { $0 + $1 + 3 }, rows: heights.reduce(0, +) + (rows.count > 1 ? 3 : 2))
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        let widths = widths(of: node, available: bounds.size.columns, in: tree)
        guard !widths.isEmpty else { return }
        let heights = heights(of: node, widths: widths, in: tree)
        let state = node.cache as? TableState ?? TableState()
        state.widths = widths
        state.heights = heights
        node.cache = state
        for (index, child) in node.children.enumerated() {
            let row = index / widths.count, column = index % widths.count
            let x = bounds.minColumn + 2 + widths[..<column].reduce(0) { $0 + $1 + 3 }
            let y = bounds.minRow + 1 + heights[..<row].reduce(0, +) + (row > 0 ? 1 : 0)
            tree.place(child, in: Rect(column: x, row: y, columns: widths[column], rows: heights[row]))
        }
    }

    func draw(_ node: Node, in region: Region) {
        guard let state = node.cache as? TableState, !state.widths.isEmpty else { return }
        let style = region.style.foreground(rule)
        func line(_ left: String, _ middle: String, _ right: String, at row: Int) {
            var text = left
            for (index, width) in state.widths.enumerated() {
                text += String(repeating: "─", count: width + 2) + (index == state.widths.count - 1 ? right : middle)
            }
            region.draw(text, at: Point(column: 0, row: row), style: style)
        }
        line("┌", "┬", "┐", at: 0)
        var y = 1
        for (row, height) in state.heights.enumerated() {
            for offset in 0..<height {
                var x = 0
                region.draw("│", at: Point(column: x, row: y + offset), style: style)
                for width in state.widths {
                    x += width + 3
                    region.draw("│", at: Point(column: x, row: y + offset), style: style)
                }
            }
            y += height
            if row == 0, state.heights.count > 1 {
                line("├", "┼", "┤", at: y)
                y += 1
            }
        }
        line("└", "┴", "┘", at: y)
    }

    func drawsDifferently(from old: any View) -> Bool { true }
}

final class TableState {
    var widths: [Int] = []
    var heights: [Int] = []
}
