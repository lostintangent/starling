/// Rows the app places itself, for a model that already knows where everything goes, such as a chat transcript that
/// keeps where each message starts. The app gives the rows that show, each with the content row it starts at, and the content row at the
/// viewport's top. The viewport draws each row there at its own width, clipped to its bounds, and reports what the
/// app needs back: each row's measured height, its own size, and the wheel. It reports its size and the heights of
/// the rows it placed each time it lays out, and the app ignores what it already knows, so a model the app replaced,
/// or one that forgot a height, learns them again.
public struct Viewport<Data: RandomAccessCollection, ID: Hashable, Row: View>: View, Primitive, InputHandler {
    var isHitTestable: Bool { true }
    let items: Data
    let id: KeyPath<Data.Element, ID>
    let top: KeyPath<Data.Element, Int>
    let offset: Int
    let onMeasure: (@MainActor (ID, Int) -> Void)?
    let onResize: (@MainActor (Size) -> Void)?
    let onScroll: (@MainActor (Int) -> Void)?
    let row: (Data.Element) -> Row

    /// - Parameters:
    ///   - top: Where each row starts, in rows of the content.
    ///   - offset: The content row at the viewport's top.
    ///   - onMeasure: Called with each placed row's height at the viewport's width, each time it lays out.
    ///   - onResize: Called with the viewport's size each time it lays out.
    ///   - onScroll: Called with lines to scroll, down for a positive number, when the wheel turns over it.
    public init(_ items: Data, id: KeyPath<Data.Element, ID>, top: KeyPath<Data.Element, Int>, offset: Int,
                onMeasure: (@MainActor (ID, Int) -> Void)? = nil, onResize: (@MainActor (Size) -> Void)? = nil,
                onScroll: (@MainActor (Int) -> Void)? = nil, @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.items = items
        self.id = id
        self.top = top
        self.offset = offset
        self.onMeasure = onMeasure
        self.onResize = onResize
        self.onScroll = onScroll
        self.row = row
    }

    func children(into children: inout [ChildView]) {
        for item in items { children.append(ChildView(identity: [.id(AnyHashable(item[keyPath: id]))], view: row(item))) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Size(columns: proposal.columns ?? tree.environment.size.columns, rows: proposal.rows ?? tree.environment.size.rows)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        for (item, child) in zip(items, node.children) {
            let height = tree.size(of: child, for: ProposedViewSize(columns: bounds.size.columns, rows: nil)).rows
            tree.place(child, in: Rect(column: bounds.minColumn, row: bounds.minRow + item[keyPath: top] - offset,
                                       columns: bounds.size.columns, rows: height))
        }
        // The app hears about sizes after the rows are placed, from the heights they were placed at, and changes it
        // makes are laid out in the same frame.
        onResize?(bounds.size)
        guard let onMeasure else { return }
        for (item, child) in zip(items, node.children) { onMeasure(item[keyPath: id], child.frame.size.rows) }
    }

    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard case .scroll(let direction) = mouse.action, direction == .up || direction == .down, let onScroll
        else { return .ignored }
        onScroll(direction == .up ? -3 : 3)
        return .handled
    }
}
