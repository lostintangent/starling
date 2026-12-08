/// A view you draw in by hand, filling the space it's offered: avatar tiles, progress bars, thumbnails.
public struct Canvas: View, Primitive {
    public var body: Never { fatalError() }

    let draw: (Region) -> Void

    public init(_ draw: @escaping (Region) -> Void) {
        self.draw = draw
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Size(columns: proposal.columns ?? 0, rows: proposal.rows ?? 0)
    }

    func draw(_ node: Node, in region: Region) { draw(region) }
}

/// The rectangle of the buffer a view draws in, with its own coordinates from its top left and a clip, and the
/// style it inherits.
public struct Region {
    let buffer: Buffer
    /// Where the view is, in the buffer's coordinates.
    let bounds: Rect
    let clip: Rect
    /// The style the view inherits from its ancestors' modifiers.
    public let style: Style

    public var size: Size { bounds.size }

    /// Draws text on one row from `point`, in `style` or else the inherited style, and returns the column after it.
    @discardableResult
    public func draw(_ text: some StringProtocol, at point: Point, style: Style? = nil) -> Int {
        let start = Point(column: bounds.minColumn + point.column, row: bounds.minRow + point.row)
        return buffer.draw(text, at: start, style: style ?? self.style, clip: clip) - bounds.minColumn
    }

    /// Fills a rectangle of the region with blanks in `style`.
    public func fill(_ rect: Rect, style: Style) {
        let rect = Rect(origin: Point(column: bounds.minColumn + rect.minColumn, row: bounds.minRow + rect.minRow),
                        size: rect.size)
        buffer.fill(rect.intersection(clip), style: style)
    }

    /// Places the terminal's cursor in the region, as a text field does.
    public func showCursor(at point: Point, shape: Cursor.Shape = .bar) {
        let position = Point(column: bounds.minColumn + point.column, row: bounds.minRow + point.row)
        if clip.contains(position) { buffer.cursor = Cursor(position: position, shape: shape) }
    }
}
