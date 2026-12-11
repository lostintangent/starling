import CoreGraphics
import CoreText
import ImageIO
import Foundation

/// What a pixel `Canvas` draws with, as SwiftUI's graphics context is: it fills and strokes paths, clips to them, and
/// draws text and pictures, in pixels from the canvas's top left. It's a value. A copy has its own opacity, blend
/// mode, clip and transform, for what it draws next, and draws into the same pixels.
public struct GraphicsContext {
    let raster: Raster
    /// The moves and scales since the canvas began, made again in order for each thing drawn.
    private var transforms: [Transform] = []
    /// The paths it clips to, where they land from the canvas's bottom left.
    private var clips: [(path: CGPath, rule: CGPathFillRule)] = []

    /// How much of what it draws shows. A fill's or a stroke's goes into its colors, and a layer's into the layer.
    public var opacity: Double = 1
    public var blendMode: BlendMode = .normal

    init(raster: Raster) {
        self.raster = raster
    }

    /// How what it draws mixes with what's there: over it, or clearing it, as a cut-out does.
    public struct BlendMode: Hashable, Sendable {
        let mode: CGBlendMode

        public static let normal = BlendMode(mode: .normal)
        public static let clear = BlendMode(mode: .clear)
    }

    /// What fills a shape or a line: a color, or a gradient from one point to another.
    public struct Shading: Sendable {
        enum Kind: Sendable {
            case color(Color)
            case linearGradient(Gradient, start: CGPoint, end: CGPoint)
        }

        let kind: Kind

        public static func color(_ color: Color) -> Shading { Shading(kind: .color(color)) }

        public static func linearGradient(_ gradient: Gradient, startPoint: CGPoint, endPoint: CGPoint) -> Shading {
            Shading(kind: .linearGradient(gradient, start: startPoint, end: endPoint))
        }
    }

    private enum Transform {
        case translate(CGFloat, CGFloat)
        case scale(CGFloat, CGFloat)
    }

    /// Moves what it draws next by `x` and `y` pixels, in its current units.
    public mutating func translateBy(x: CGFloat, y: CGFloat) { transforms.append(.translate(x, y)) }

    /// Scales what it draws next.
    public mutating func scaleBy(x: CGFloat, y: CGFloat) { transforms.append(.scale(x, y)) }

    /// Keeps what it draws next inside `path` too.
    public mutating func clip(to path: Path, style: FillStyle = FillStyle()) {
        let clip = transforms.isEmpty ? path.cgPath(flippedIn: raster.height)
            : path.cgPath(transform.concatenating(raster.flip))
        clips.append((clip, style.rule))
    }

    public func fill(_ path: Path, with shading: Shading, style: FillStyle = FillStyle()) {
        draw { context in
            let isFlipped = place(in: context)
            // A rectangle fills as CoreGraphics fills one, which isn't quite as it fills a path.
            if case .color(let color) = shading.kind, var rect = path.rect {
                if isFlipped { rect.origin.y = raster.height - rect.maxY }
                context.setFillColor(raster.color(color, opacity: opacity))
                return context.fill(rect)
            }
            context.addPath(isFlipped ? path.cgPath(flippedIn: raster.height) : path.cgPath())
            switch shading.kind {
            case .color(let color):
                context.setFillColor(raster.color(color, opacity: opacity))
                context.fillPath(using: style.rule)
            case .linearGradient(let gradient, let start, let end):
                context.clip(using: style.rule)
                drawGradient(gradient, from: start, to: end, in: context)
            }
        }
    }

    public func stroke(_ path: Path, with shading: Shading, style: StrokeStyle) {
        draw { context in
            context.addPath(place(in: context) ? path.cgPath(flippedIn: raster.height) : path.cgPath())
            context.setLineWidth(style.lineWidth)
            context.setLineCap(style.lineCap == .round ? .round : .butt)
            context.setLineJoin(style.lineJoin == .round ? .round : .miter)
            switch shading.kind {
            case .color(let color):
                context.setStrokeColor(raster.color(color, opacity: opacity))
                context.strokePath()
            case .linearGradient(let gradient, let start, let end):
                context.replacePathWithStrokedPath()
                context.clip()
                drawGradient(gradient, from: start, to: end, in: context)
            }
        }
    }

    public func stroke(_ path: Path, with shading: Shading, lineWidth: CGFloat = 1) {
        stroke(path, with: shading, style: StrokeStyle(lineWidth: lineWidth))
    }

    /// Draws what `content` draws as one layer, which then shows at this context's opacity and blend mode, so shapes
    /// that overlap inside it fade as one. Inside, drawing starts over at full opacity, with the normal blend mode
    /// and this context's transform.
    public func drawLayer(content: (inout GraphicsContext) throws -> Void) rethrows {
        let context = raster.context
        context.saveGState()
        defer { context.restoreGState() }
        clip(context)
        context.setAlpha(opacity)
        context.setBlendMode(blendMode.mode)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { context.endTransparencyLayer() }
        var layer = GraphicsContext(raster: raster)
        layer.transforms = transforms
        try content(&layer)
    }

    /// Draws `text` centered on its glyphs at `point`, as a letter sits in the middle of an avatar, in each run's font
    /// and ink, black where it has none, and bold where it's `.bold()`.
    @MainActor
    public func draw(_ text: Text, at point: CGPoint) {
        let string = NSMutableAttributedString()
        for run in text.runs {
            let font = run.emphasis.font ?? .system(size: 13)
            let isBold = font.weight == .bold || run.emphasis.adding.contains(.bold)
            string.append(NSAttributedString(string: run.string, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font.ctFont(bold: isBold),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                    raster.color(run.emphasis.foreground ?? .rgb(0, 0, 0), opacity: opacity),
            ]))
        }
        let line = CTLineCreateWithAttributedString(string)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        draw { context in
            transformUpright(context)
            context.textPosition = CGPoint(x: point.x - bounds.midX, y: raster.height - point.y - bounds.midY)
            CTLineDraw(line, context)
        }
    }

    /// Draws `picture` scaled to fill `rect`, smoothly.
    public func draw(_ picture: Picture, in rect: CGRect) {
        draw { context in
            transformUpright(context)
            context.setAlpha(opacity)
            context.interpolationQuality = .high
            context.draw(picture.image, in: CGRect(x: rect.minX, y: raster.height - rect.maxY, width: rect.width,
                                                   height: rect.height))
        }
    }

    // MARK: Drawing

    /// The transform its moves and scales make, from its own pixels to the canvas's.
    private var transform: CGAffineTransform {
        transforms.reduce(.identity) { transform, step in
            switch step {
            case .translate(let x, let y): transform.translatedBy(x: x, y: y)
            case .scale(let x, let y): transform.scaledBy(x: x, y: y)
            }
        }
    }

    /// Runs `body` with CoreGraphics set to this context's clip and blend mode, drawing from the canvas's bottom left,
    /// then sets it back.
    private func draw(_ body: (CGContext) -> Void) {
        let context = raster.context
        context.saveGState()
        defer { context.restoreGState() }
        clip(context)
        context.setBlendMode(blendMode.mode)
        body(context)
    }

    /// Sets CoreGraphics up for a shape this context draws, and returns whether the shape must be built where it lands
    /// from the bottom left, as it is untransformed. Transformed, CoreGraphics turns the canvas over and makes the
    /// moves and scales, in their order, and the shape is built as it's given.
    private func place(in context: CGContext) -> Bool {
        guard !transforms.isEmpty else { return true }
        context.concatenate(raster.flip)
        for step in transforms {
            switch step {
            case .translate(let x, let y): context.translateBy(x: x, y: y)
            case .scale(let x, let y): context.scaleBy(x: x, y: y)
            }
        }
        return false
    }

    /// Makes this context's transform for text and pictures, which CoreGraphics draws upright from the bottom left,
    /// so they're placed from there, where a point in the transform takes them.
    private func transformUpright(_ context: CGContext) {
        guard !transforms.isEmpty else { return }
        context.concatenate(raster.flip.concatenating(transform).concatenating(raster.flip))
    }

    private func clip(_ context: CGContext) {
        for clip in clips {
            context.addPath(clip.path)
            context.clip(using: clip.rule)
        }
    }

    /// Draws `gradient` from `start` to `end`, which an untransformed context turns over as it does a path.
    private func drawGradient(_ gradient: Gradient, from start: CGPoint, to end: CGPoint, in context: CGContext) {
        var (start, end) = (start, end)
        if transforms.isEmpty {
            start.y = raster.height - start.y
            end.y = raster.height - end.y
        }
        let count = gradient.colors.count
        let colors = gradient.colors.map { raster.color($0, opacity: opacity) } as CFArray
        let locations = (0..<count).map { CGFloat($0) / CGFloat(max(1, count - 1)) }
        guard let gradient = CGGradient(colorsSpace: raster.space, colors: colors, locations: locations) else { return }
        context.drawLinearGradient(gradient, start: start, end: end, options: [])
    }
}

/// The pixels a canvas draws into: an sRGB bitmap with alpha, which CoreGraphics draws into from its bottom left, and
/// a canvas from its top left. What's drawn without a transform is built where it lands from the bottom left, as an app
/// drawing straight into CoreGraphics builds it, so it comes out the same to the bit.
final class Raster {
    let context: CGContext
    let space: CGColorSpace
    let height: CGFloat
    /// What turns the canvas's pixels over into CoreGraphics', and back.
    let flip: CGAffineTransform

    init?(width: Int, height: Int) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        self.context = context
        self.space = space
        self.height = CGFloat(height)
        flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height))
    }

    /// `color`'s red, green and blue, at `opacity`. The terminal's own colors aren't a canvas's, so they're black.
    func color(_ color: Color, opacity: Double) -> CGColor {
        let (red, green, blue): (UInt8, UInt8, UInt8) = switch color {
        case .rgb(let red, let green, let blue): (red, green, blue)
        case .palette(let index): Color.rgb(ofPalette: index)
        case .default: (0, 0, 0)
        }
        return CGColor(srgbRed: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, alpha: opacity)
    }

    /// The pixels as PNG.
    func png() -> [UInt8]? {
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return [UInt8](data as Data)
    }
}
