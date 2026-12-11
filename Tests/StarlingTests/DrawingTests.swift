import CoreGraphics
import Foundation
import ImageIO
import Testing
import Starling

/// What an image's PNG holds, as red, green, blue and alpha from 0 to 255, from its top left.
private struct Pixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: TerminalImage?) {
        guard let image, let source = CGImageSourceCreateWithData(Data(image.png) as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let (width, height) = (decoded.width, decoded.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(decoded, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        (self.width, self.height, self.bytes) = (width, height, bytes)
    }

    subscript(x: Int, y: Int) -> (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
        let index = (y * width + x) * 4
        return (bytes[index], bytes[index + 1], bytes[index + 2], bytes[index + 3])
    }

    /// The smallest rectangle holding every pixel that shows.
    var inked: (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
        var box: (Int, Int, Int, Int)?
        for y in 0..<height {
            for x in 0..<width where self[x, y].alpha > 0 {
                box = box.map { (min($0.0, x), min($0.1, y), max($0.2, x), max($0.3, y)) } ?? (x, y, x, y)
            }
        }
        return box
    }
}

@MainActor
@Suite struct DrawingTests {
    private let red = Color.rgb(255, 0, 0), blue = Color.rgb(0, 0, 255)

    /// A canvas `columns` by `rows` cells of 10 by 10 pixels.
    private func draw(_ columns: Int = 2, _ rows: Int = 2, _ renderer: @escaping (inout GraphicsContext, CGSize) -> Void)
        -> Pixels? {
        Pixels(ImageRenderer(content: Canvas(renderer: renderer), size: Size(columns: columns, rows: rows),
                             cell: Size(columns: 10, rows: 10)).image)
    }

    @Test func aCanvasDrawsFromItsTopLeftInCellsOfTheirPixelsAndIsClearWhereNothingIs() throws {
        var drawnSize = CGSize.zero
        let pixels = try #require(draw(3, 2) { context, size in
            drawnSize = size
            context.fill(Path(CGRect(x: 0, y: 0, width: 30, height: 5)), with: .color(red))
        })
        #expect(drawnSize == CGSize(width: 30, height: 20) && pixels.width == 30 && pixels.height == 20)
        #expect(pixels[15, 2] == (255, 0, 0, 255) && pixels[15, 10].alpha == 0)
    }

    @Test func fillsStrokesGradientsAndClipsDrawWhereTheirPathsSay() throws {
        let pixels = try #require(draw { context, _ in
            // An even-odd frame, a gradient down a rect, and a round line clipped to the left half.
            context.fill(Path { path in
                path.move(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: 20, y: 0))
                path.addLine(to: CGPoint(x: 20, y: 8))
                path.addLine(to: CGPoint(x: 0, y: 8))
                path.closeSubpath()
                path.move(to: CGPoint(x: 4, y: 2))
                path.addLine(to: CGPoint(x: 16, y: 2))
                path.addLine(to: CGPoint(x: 16, y: 6))
                path.addLine(to: CGPoint(x: 4, y: 6))
                path.closeSubpath()
            }, with: .color(red), style: FillStyle(eoFill: true))
            context.fill(Path(CGRect(x: 0, y: 10, width: 4, height: 10)),
                         with: .linearGradient(Gradient(colors: [.rgb(255, 255, 255), .rgb(0, 0, 0)]),
                                               startPoint: CGPoint(x: 0, y: 10), endPoint: CGPoint(x: 0, y: 20)))
            var left = context
            left.clip(to: Path(CGRect(x: 0, y: 0, width: 10, height: 20)))
            left.stroke(Path { path in
                path.move(to: CGPoint(x: 6, y: 15))
                path.addLine(to: CGPoint(x: 18, y: 15))
            }, with: .color(blue), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        })
        #expect(pixels[1, 1] == (255, 0, 0, 255) && pixels[10, 4].alpha == 0)
        #expect(pixels[1, 11].red > 200 && pixels[1, 18].red < 60 && pixels[1, 18].alpha == 255)
        #expect(pixels[8, 15] == (0, 0, 255, 255) && pixels[14, 15].alpha == 0 && pixels[8, 11].alpha == 0)
    }

    @Test func opacityGoesIntoAFillAndALayerFadesAsOneAndClearCutsThrough() throws {
        let pixels = try #require(draw { context, _ in
            var faint = context
            faint.opacity = 0.5
            faint.fill(Path(CGRect(x: 0, y: 0, width: 10, height: 10)), with: .color(red))
            // Two overlapping squares in a layer at half opacity show as one, half as strong where they overlap too.
            faint.drawLayer { layer in
                layer.fill(Path(CGRect(x: 10, y: 0, width: 8, height: 8)), with: .color(blue))
                layer.fill(Path(CGRect(x: 12, y: 2, width: 8, height: 8)), with: .color(blue))
            }
            context.fill(Path(CGRect(x: 0, y: 10, width: 20, height: 10)), with: .color(blue))
            var cut = context
            cut.blendMode = .clear
            cut.fill(Path(ellipseIn: CGRect(x: 5, y: 11, width: 8, height: 8)), with: .color(red))
        })
        #expect(abs(Int(pixels[5, 5].alpha) - 128) <= 1 && abs(Int(pixels[14, 4].alpha) - 128) <= 1)
        #expect(pixels[9, 15].alpha == 0 && pixels[1, 15] == (0, 0, 255, 255))
    }

    @Test func movesAndScalesTakeWhatsDrawnAfterThem() throws {
        let pixels = try #require(draw { context, _ in
            context.translateBy(x: 10, y: 10)
            context.scaleBy(x: 2, y: 2)
            context.fill(Path(CGRect(x: 0, y: 0, width: 2, height: 2)), with: .color(red))
        })
        #expect(pixels[11, 11] == (255, 0, 0, 255) && pixels[14, 14].alpha == 0 && pixels[9, 9].alpha == 0)
    }

    @Test func textSitsCenteredOnItsGlyphsInItsInk() throws {
        let pixels = try #require(draw(4, 4) { context, size in
            context.draw(Text("A").font(.system(size: 24, weight: .bold)).foregroundStyle(.rgb(0, 128, 0)),
                         at: CGPoint(x: size.width / 2, y: size.height / 2))
        })
        let box = try #require(pixels.inked)
        // Its glyph is centered within a pixel each way, and upright, wider at its foot than its apex.
        #expect(abs(Double(box.minX + box.maxX) / 2 - 20) <= 1 && abs(Double(box.minY + box.maxY) / 2 - 20) <= 1)
        let apex = (box.minX...box.maxX).filter { pixels[$0, box.minY + 1].alpha > 0 }.count
        let foot = (box.minX...box.maxX).filter { pixels[$0, box.maxY - 1].alpha > 0 }.count
        let solid = (box.minY...box.maxY).flatMap { y in (box.minX...box.maxX).map { pixels[$0, y] } }.filter { $0.alpha == 255 }
        #expect(apex < foot && !solid.isEmpty && solid.allSatisfy { $0 == (0, 128, 0, 255) })
    }

    @Test func aPictureFillsItsRectUpright() throws {
        // A picture red on top and blue below, drawn into the canvas's lower half.
        let context = try #require(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 1, width: 2, height: 1))
        let picture = Picture(cgImage: try #require(context.makeImage()))
        let pixels = try #require(draw { context, _ in
            context.draw(picture, in: CGRect(x: 0, y: 10, width: 20, height: 10))
        })
        #expect(pixels[10, 5].alpha == 0 && pixels[10, 11].red > 200 && pixels[10, 19].blue > 200)
    }
}
