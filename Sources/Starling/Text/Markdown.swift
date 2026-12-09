/// Markdown drawn in cells, from blocks an app parses: paragraphs, headings, list items, quotes, code, tables and
/// rules, each holding `Text` with its inline styles. toy parses with TranscriptKit, so it draws exactly the blocks
/// the Apple apps do. Each block is its own view, so as a message grows only its last block lays out again.
public struct Markdown: View, @MainActor Equatable {
    public enum Block: @MainActor Equatable {
        case paragraph(Text)
        case heading(level: Int, Text)
        /// A list item with its marker as written, such as `-` or `2.`, nested `depth` levels.
        case listItem(marker: String, Text, depth: Int)
        case quote(Text)
        case code(language: String, String)
        /// A table's rows, the first its header.
        case table([[Text]])
        case rule
    }

    let blocks: [Block]
    let style: MarkdownStyle

    public init(_ blocks: [Block], style: MarkdownStyle = MarkdownStyle()) {
        self.blocks = blocks
        self.style = style
    }

    public var body: some View {
        VStack(alignment: .leading) {
            ForEach(blocks.indices, id: \.self) { index in
                MarkdownBlockView(block: blocks[index], style: style,
                                  gap: index > 0 && !Self.isListItem(blocks[index - 1], then: blocks[index]))
            }
        }
    }

    /// A list's items sit line under line, and every other block has a blank line before it.
    private static func isListItem(_ previous: Block, then block: Block) -> Bool {
        if case .listItem = previous, case .listItem = block { return true }
        return false
    }
}

/// The colors Markdown draws its marks in, from the app's theme.
public struct MarkdownStyle: Equatable, Sendable {
    /// List markers, a code block's language, and comments in code.
    public var secondary: Color
    /// A quote's bar, a table's lines and a rule.
    public var rule: Color
    /// The fill under code, inline and in blocks.
    public var raise: Color
    /// Strings in code.
    public var string: Color

    public init(secondary: Color = .palette(8), rule: Color = .palette(8), raise: Color = .default,
                string: Color = .palette(2)) {
        self.secondary = secondary
        self.rule = rule
        self.raise = raise
        self.string = string
    }
}

struct MarkdownBlockView: View, @MainActor Equatable {
    let block: Markdown.Block
    let style: MarkdownStyle
    let gap: Bool

    var body: some View {
        content.padding(.top, gap ? 1 : 0)
    }

    @ViewBuilder
    private var content: some View {
        switch block {
        case .paragraph(let text):
            text
        case .heading(let level, let text):
            text.bold().underline(level == 1)
        case .listItem(let marker, let text, let depth):
            HStack(alignment: .top, spacing: 1) {
                Text(Self.bullet(for: marker)).foregroundStyle(style.secondary)
                text
            }
            .padding(.leading, 2 * depth)
        case .quote(let text):
            text.italic()
                .padding(.leading, 2)
                .background(alignment: .leading) {
                    Canvas { region in
                        for row in 0..<region.size.rows {
                            region.draw("▎", at: Point(column: 0, row: row), style: region.style.foreground(style.rule))
                        }
                    }
                    .frame(width: 1)
                }
        case .code(let language, let code):
            VStack(alignment: .leading) {
                if !language.isEmpty { Text(language).foregroundStyle(style.secondary) }
                CodeHighlighting.text(code, language: language, style: style)
            }
            .padding(.horizontal, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(style.raise)
        case .table(let rows):
            MarkdownTable(rows: rows, rule: style.rule)
        case .rule:
            Divider().foregroundStyle(style.rule)
        }
    }

    /// A bullet for `-`, `*` and `+`, and a number as it's written.
    private static func bullet(for marker: String) -> String {
        ["-", "*", "+"].contains(marker) ? "•" : marker
    }
}

/// A table drawn in light box-drawing lines, each column as wide as its widest cell, or narrower in proportion
/// when they don't all fit, with its cells wrapped to their columns.
struct MarkdownTable: View, Primitive, @MainActor Equatable {
    var isHitTestable: Bool { true }
    let rows: [[Text]]
    let rule: Color

    var body: Never { fatalError() }

    private var columnCount: Int { rows.map(\.count).max() ?? 0 }

    func children(into children: inout [ChildView]) {
        for (row, cells) in rows.enumerated() {
            for column in 0..<columnCount {
                let text = column < cells.count ? cells[column] : Text("")
                children.append(ChildView(identity: [.index(row), .index(column)],
                                          view: row == 0 ? AnyView(text.bold()) : AnyView(text)))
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
