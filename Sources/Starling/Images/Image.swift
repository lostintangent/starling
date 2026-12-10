/// A picture in a box of cells. Where the terminal draws kitty graphics or iTerm2's inline images, it's drawn with
/// Unicode placeholders, so it's ordinary cells that scroll, clip and diff like text, and under `.opacity` or a dim it
/// shows the variant `faded` makes for its opacity, since a terminal can't mix an image's colors itself. With inline
/// images, the renderer draws the part of the image its placeholders show over them. Everywhere else it's a
/// half-block thumbnail.
public struct Image: View, Primitive {
    var isHitTestable: Bool { true }
    var readsNothing: Bool { true }
    let image: TerminalImage
    let faded: (@MainActor (Double) -> TerminalImage)?

    public init(_ image: TerminalImage, faded: (@MainActor (Double) -> TerminalImage)? = nil) {
        self.image = image
        self.faded = faded
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size { image.size }

    func draw(_ node: Node, in region: Region) {
        guard region.imagePlaceholders else {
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
        let cells = region.shown.intersection(Rect(origin: .zero, size: shown.size))
        region.buffer.drawPlaceholders(cells, at: region.bounds.origin, style: style)
    }

    func drawsDifferently(from old: any View) -> Bool { (old as? Image)?.image != image }
}
