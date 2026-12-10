/// A view you draw in by hand, filling the space it's offered: avatar tiles, progress bars, thumbnails.
public struct Canvas: View, Primitive {
    var isHitTestable: Bool { true }
    var readsNothing: Bool { true }
    let draw: (Region) -> Void

    public init(_ draw: @escaping (Region) -> Void) {
        self.draw = draw
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Size(columns: proposal.columns ?? 0, rows: proposal.rows ?? 0)
    }

    func draw(_ node: Node, in region: Region) { draw(region) }
    func drawsDifferently(from old: any View) -> Bool { true }
}

/// The rectangle of the buffer a view draws in, with its own coordinates from its top left and a clip, and the
/// style it inherits. A region that's fading in or dimmed mixes every color it draws toward the terminal's background.
public struct Region {
    let buffer: Buffer
    /// Where the view is, in the buffer's coordinates.
    let bounds: Rect
    let clip: Rect
    /// The style the view inherits from its ancestors' modifiers.
    public let style: Style
    /// How much of its own colors the region shows.
    let opacity: Double
    /// How far its ink is mixed toward the terminal's foreground.
    let flash: Double
    /// The terminal's own ink and fill, which a color mixes with when the terminal's own is all that's known.
    let ink: (UInt8, UInt8, UInt8)
    let paper: (UInt8, UInt8, UInt8)
    /// The node drawing, which owns the cursor it places.
    let node: Int
    /// Whether motion is reduced, which holds the cursor steady.
    let reducesMotion: Bool
    /// Whether images draw as placeholders, where the terminal draws kitty graphics or inline images. When the
    /// terminal's capabilities change, every view draws again.
    let imagePlaceholders: Bool

    public var size: Size { bounds.size }

    /// The part of the region its clip shows, from its own top left.
    var shown: Rect {
        let shown = bounds.intersection(clip)
        return Rect(column: shown.minColumn - bounds.minColumn, row: shown.minRow - bounds.minRow,
                    columns: shown.size.columns, rows: shown.size.rows)
    }

    /// Draws text on one row from `point`, in `style` or else the inherited style, and returns the column after it.
    @discardableResult
    public func draw(_ text: some StringProtocol, at point: Point, style: Style? = nil) -> Int {
        let start = Point(column: bounds.minColumn + point.column, row: bounds.minRow + point.row)
        return buffer.draw(text, at: start, style: faded(style ?? self.style), clip: clip) - bounds.minColumn
    }

    /// Fills a rectangle of the region with blanks in `style`.
    public func fill(_ rect: Rect, style: Style) {
        let rect = Rect(origin: Point(column: bounds.minColumn + rect.minColumn, row: bounds.minRow + rect.minRow),
                        size: rect.size)
        buffer.fill(rect.intersection(clip), style: faded(style))
    }

    /// Places the terminal's cursor in the region, as a text field does, blinking unless motion is reduced. It stays
    /// until the view hides it or goes.
    func showCursor(at point: Point, shape: Cursor.Shape = .bar) {
        let position = Point(column: bounds.minColumn + point.column, row: bounds.minRow + point.row)
        guard Rect(origin: bounds.origin, size: bounds.size).contains(position) else { return hideCursor() }
        buffer.cursor = Cursor(position: position, shape: shape, blinks: !reducesMotion)
        buffer.cursorOwner = node
    }

    /// Hides the terminal's cursor if this view placed it.
    func hideCursor() {
        guard buffer.cursorOwner == node else { return }
        buffer.cursor = nil
        buffer.cursorOwner = nil
    }

    /// `color` mixed toward `other` by `amount`, where 0 keeps it and 1 is the other, with the terminal's own colors
    /// standing in for `.default`.
    func mix(_ color: Color, with other: Color, by amount: Double, isBackground: Bool = false) -> Color {
        let fallback = isBackground ? paper : ink
        return Color.mix(color.components(default: fallback), other.components(default: fallback), by: amount)
    }

    func faded(_ style: Style) -> Style {
        var style = style
        if flash > 0 { style.foreground = Color.mix(style.foreground.components(default: ink), ink, by: flash) }
        guard opacity < 1 else { return style }
        style.foreground = Color.mix(paper, style.foreground.components(default: ink), by: opacity)
        if style.background != .default {
            style.background = Color.mix(paper, style.background.components(default: paper), by: opacity)
        }
        return style
    }
}
