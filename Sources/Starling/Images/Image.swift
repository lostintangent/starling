/// A picture in a box of cells. Where the terminal draws kitty graphics or iTerm2's inline images, it's drawn with
/// Unicode placeholders, so it's ordinary cells that scroll, clip and diff like text, and under a fade or a dim it
/// shows the variant `faded` makes for its opacity, since a terminal can't mix an image's colors itself. With inline
/// images, the renderer draws the part of the image its placeholders show over them. Everywhere else it's a
/// half-block thumbnail.
public struct Image: View, Primitive {
    var isHitTestable: Bool { true }
    public var body: Never { fatalError() }

    let image: TerminalImage
    let faded: (@MainActor (Double) -> TerminalImage)?

    public init(_ image: TerminalImage, faded: (@MainActor (Double) -> TerminalImage)? = nil) {
        self.image = image
        self.faded = faded
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size { image.size }

    // Reading the capabilities while the node is evaluated keeps how it draws with it.
    func children(of node: Node, into children: inout [ChildView]) {
        let capabilities = EnvironmentValues.current.capabilities
        let state = node.cache as? ImageState ?? ImageState()
        state.usesPlaceholders = capabilities.kittyGraphics || capabilities.inlineImages
        node.cache = state
    }

    func draw(_ node: Node, in region: Region) {
        guard (node.cache as? ImageState)?.usesPlaceholders ?? false else {
            if let pixels = image.halfBlocks { HalfBlocks.draw(pixels, size: image.size, in: region) }
            return
        }
        let opacity = node.inherited.imageOpacity
        let shown = opacity < 1 ? faded?(opacity) ?? image : image
        region.buffer.images.insert(shown)
        // A placeholder's ink is the image's id, so it's drawn exactly, never faded or brought down to fewer colors.
        // Its fill is the one it's drawn on, which shows wherever the image is transparent.
        let style = Style(foreground: shown.color, background: region.faded(region.style).background,
                          attributes: .placeholder)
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

/// Whether an image draws with placeholders, as the terminal's capabilities said when it was last evaluated.
final class ImageState {
    var usesPlaceholders = false
}
