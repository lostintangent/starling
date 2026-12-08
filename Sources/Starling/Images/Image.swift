/// A picture in a box of cells, drawn with the kitty graphics protocol's Unicode placeholders, so it's ordinary cells
/// that scroll, clip and diff like text. It's only for a terminal whose capabilities say it draws kitty graphics, and
/// an app shows something else, such as an avatar's initial, everywhere else. Under a fade or a dim it shows the
/// variant `faded` makes for its opacity, since a terminal can't mix an image's colors itself.
public struct Image: View, Primitive {
    public var body: Never { fatalError() }

    let image: TerminalImage
    let faded: (@MainActor (Double) -> TerminalImage)?

    public init(_ image: TerminalImage, faded: (@MainActor (Double) -> TerminalImage)? = nil) {
        self.image = image
        self.faded = faded
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size { image.size }

    func draw(_ node: Node, in region: Region) {
        let opacity = node.inherited.opacity
        let shown = opacity < 1 ? faded?(opacity) ?? image : image
        region.buffer.images.insert(shown)
        // A placeholder's ink is the image's id, so it's drawn exactly, never faded or brought down to fewer colors.
        let style = Style(foreground: shown.color, attributes: .placeholder)
        for row in 0..<min(shown.size.rows, region.size.rows) {
            for column in 0..<min(shown.size.columns, region.size.columns) {
                region.buffer.draw(shown.placeholder(row: row, column: column),
                                   at: Point(column: region.bounds.minColumn + column, row: region.bounds.minRow + row),
                                   style: style, clip: region.clip)
            }
        }
    }

    func drawsDifferently(from old: any View) -> Bool { (old as? Image)?.image != image }
}
