import CoreGraphics
import CoreText
import Foundation

/// Makes a terminal image of what a pixel `Canvas` draws, as SwiftUI's image renderer does: `size` cells big, at
/// `cell` pixels a cell, transparent wherever nothing's drawn. Show it with `Image`, and keep it while it's in use, so
/// the terminal is sent it once.
@MainActor
public struct ImageRenderer {
    let content: Canvas<GraphicsContext>
    let size: Size
    let cell: Size

    public init(content: Canvas<GraphicsContext>, size: Size, cell: Size) {
        self.content = content
        self.size = size
        self.cell = cell
    }

    /// The image, or nil where it has no pixels or couldn't be made.
    public var image: TerminalImage? {
        let (width, height) = (size.columns * cell.columns, size.rows * cell.rows)
        guard width > 0, height > 0, let raster = Raster(width: width, height: height) else { return nil }
        var context = GraphicsContext(raster: raster)
        content.draw(&context, CGSize(width: width, height: height))
        return raster.png().map { TerminalImage(png: $0, size: size) }
    }
}

extension Canvas where Surface == GraphicsContext {
    /// A canvas drawn in pixels, from its top left, which an `ImageRenderer` makes an image of. `renderer` draws in
    /// `context`, given the canvas's size in pixels.
    public init(renderer: @escaping (inout GraphicsContext, CGSize) -> Void) {
        draw = renderer
    }
}

/// A decoded picture a canvas draws, such as a channel's uploaded image.
public struct Picture: Sendable {
    let image: CGImage

    public init(cgImage: CGImage) {
        image = cgImage
    }
}

/// The font text draws in on a canvas: the system's, at a size in pixels and a weight. A terminal draws text in its
/// own font, so only a canvas reads it.
public struct Font: Hashable, Sendable {
    let size: CGFloat
    let weight: Weight

    public static func system(size: CGFloat, weight: Weight = .regular) -> Font {
        Font(size: size, weight: weight)
    }

    public struct Weight: Hashable, Sendable {
        let isBold: Bool

        public static let regular = Weight(isBold: false)
        public static let bold = Weight(isBold: true)
    }

    func ctFont(bold: Bool) -> CTFont {
        CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
    }
}

extension Text {
    /// The font the text draws in on a canvas, unless a run says its own.
    public func font(_ font: Font) -> Text { emphasized { $0.font = $0.font ?? font } }
}
