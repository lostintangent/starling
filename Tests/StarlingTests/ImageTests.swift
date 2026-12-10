import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Starling
import StarlingTesting

@MainActor
@Suite struct ImageTests {
    private let png: [UInt8] = Array("not really a png, but bytes all the same".utf8)

    @Test func anImageTakesItsCellsBesideTextAsPlaceholdersThatNameIt() {
        let image = TerminalImage(png: png, size: Size(columns: 3, rows: 2))
        let host = TestHost(size: Size(columns: 6, rows: 2),
                            capabilities: Capabilities(kittyGraphics: true, colorDepth: .truecolor)) {
            HStack { Image(image); Text("ok") }
        }
        // The placeholder cells carry the image's id in their ink, each a cell wide.
        let id = image.id
        let ink = host.terminal.style(at: Point(column: 1, row: 1)).foreground
        #expect(ink == .rgb(UInt8(truncatingIfNeeded: id >> 16), UInt8(truncatingIfNeeded: id >> 8), UInt8(truncatingIfNeeded: id)))
        #expect(host.terminal.character(at: Point(column: 2, row: 1))?.unicodeScalars.first?.value == 0x10eeee)
        #expect(host.screen.contains("ok"))
    }

    @Test func anImageScrolledPartlyOutOfViewDrawsTheCellsThatShowWithTheirOwnPlaceholders() {
        struct Row: Hashable { let id = 0, top = 0 }
        let image = TerminalImage(png: png, size: Size(columns: 2, rows: 3))
        let host = TestHost(size: Size(columns: 3, rows: 2),
                            capabilities: Capabilities(kittyGraphics: true, colorDepth: .truecolor)) {
            Viewport([Row()], id: \.id, top: \.top, offset: 1) { _ in Image(image) }
        }
        // The top row of the screen is the image's second, and each cell names its own row and column.
        for row in 0..<2 {
            for column in 0..<2 {
                let scalars = host.terminal.character(at: Point(column: column, row: row))?.unicodeScalars.map(\.value)
                #expect(scalars == [0x10eeee, Diacritics.values[row + 1], Diacritics.values[column]])
            }
        }
    }

    @Test func placeholdersKeepTheFillTheyreDrawnOnAndDimItWithTheirRow() {
        let image = TerminalImage(png: png, size: Size(columns: 1, rows: 1))
        let fill = Color.rgb(40, 60, 200)
        func row(opacity: Double) -> TestHost {
            TestHost(size: Size(columns: 3, rows: 1), capabilities: Capabilities(kittyGraphics: true, colorDepth: .truecolor)) {
                HStack(spacing: 0) { Image(image); Text("ok") }.background(fill).opacity(opacity)
            }
        }
        // Where the image is transparent, its cell's fill shows, so it's the row's.
        let lit = row(opacity: 1)
        #expect(lit.terminal.style(at: .zero).background == fill)
        // Dimmed, it mixes like the text's beside it, while the ink still names the image exactly.
        let dimmed = row(opacity: 0.5).terminal
        #expect(dimmed.style(at: .zero).background == dimmed.style(at: Point(column: 1, row: 0)).background)
        #expect(dimmed.style(at: .zero).background != fill)
        #expect(dimmed.style(at: .zero).foreground == image.color)
    }

    @Test func theTransmissionPlacesTheImageForPlaceholdersAndChunksIt() {
        let big = TerminalImage(png: [UInt8](repeating: 7, count: 6000), size: Size(columns: 3, rows: 2))
        let text = String(decoding: big.transmission(), as: UTF8.self)
        #expect(text.hasPrefix("\u{1b}_Ga=T,U=1,f=100,q=2,i=\(big.id),c=3,r=2,m=1;"))
        #expect(text.components(separatedBy: "\u{1b}_G").count == 3)
        #expect(text.hasSuffix("\u{1b}\\") && text.contains("\u{1b}_Gm=0;"))
    }

    @Test func pastItsBudgetTheRendererDeletesImagesNoCellShowsAndSendsThemAgainWhenShown() {
        // The terminal keeps 100 bytes for each image, and may keep 250.
        func image() -> TerminalImage { TerminalImage(png: [UInt8](repeating: 1, count: 100), size: Size(columns: 1, rows: 1)) }
        let (a, b, c) = (image(), image(), image())
        let buffer = Buffer(size: Size(columns: 3, rows: 1))
        var renderer = Renderer(capabilities: Capabilities(colorDepth: .palette))
        renderer.imageBudget = 250
        func show(_ image: TerminalImage, at column: Int) {
            buffer.images.insert(image)
            buffer.draw(TerminalImage.placeholder(row: 0, column: 0), at: Point(column: column, row: 0),
                        style: Style(foreground: image.color, attributes: .placeholder))
        }
        func frame() -> String {
            var output: [UInt8] = []
            renderer.render(buffer, into: &output)
            return String(decoding: output, as: UTF8.self)
        }
        func sends(_ image: TerminalImage) -> String { "a=T,U=1,f=100,q=2,i=\(image.id)," }
        func deletes(_ image: TerminalImage) -> String { "a=d,d=I,q=2,i=\(image.id)\u{1b}" }

        show(a, at: 0)
        show(b, at: 1)
        let first = frame()
        #expect(first.contains(sends(a)) && first.contains(sends(b)))
        // A placeholder's ink is written exactly even when the terminal draws only 256 colors.
        #expect(first.contains(";38;2;"))
        // A goes out of sight, and C would take the terminal past its budget, so A is deleted before C is sent.
        buffer.draw("x", at: .zero)
        show(c, at: 2)
        let third = frame()
        #expect(third.contains(deletes(a)) && !third.contains(deletes(b)))
        #expect(third.range(of: deletes(a))!.lowerBound < third.range(of: sends(c))!.lowerBound)
        // A comes back and is sent again, while B and C, which the terminal has, aren't. Every image is shown, so
        // none is deleted, even past the budget.
        show(a, at: 0)
        show(b, at: 1)
        show(c, at: 2)
        let fourth = frame()
        #expect(fourth.contains(sends(a)) && !fourth.contains(sends(b)) && !fourth.contains(sends(c)))
        #expect(!fourth.contains("a=d"))
        // After an invalidation, the terminal may have lost them all, so each is sent again as it's drawn.
        renderer.invalidate()
        show(a, at: 0)
        show(b, at: 1)
        show(c, at: 2)
        let fifth = frame()
        #expect([a, b, c].allSatisfy { fifth.contains(sends($0)) } && !fifth.contains("a=d"))
    }

    /// A PNG of `pixels`, row after row, each red, green, blue and alpha from its low byte up.
    private func png(width: Int, height: Int, _ pixels: [UInt32]) throws -> [UInt8] {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        pixels.withUnsafeBytes { context.data!.copyMemory(from: $0.baseAddress!, byteCount: pixels.count * 4) }
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return [UInt8](data as Data)
    }

    @Test func withInlineImagesTheRendererDrawsThePartOfAnImageItsCellsShow() throws {
        // Two cells by two, each a pixel wide and two high: red above and blue below.
        let (red, blue): (UInt32, UInt32) = (0xff00_00ff, 0xffff_0000)
        let png = try png(width: 2, height: 4, [red, red, red, red, blue, blue, blue, blue])
        let image = TerminalImage(png: png, size: Size(columns: 2, rows: 2))
        let buffer = Buffer(size: Size(columns: 4, rows: 3))
        var renderer = Renderer(capabilities: Capabilities(inlineImages: true, colorDepth: .truecolor))
        func show(at origin: Point) {
            buffer.images.insert(image)
            for row in 0..<2 {
                for column in 0..<2 {
                    buffer.draw(TerminalImage.placeholder(row: row, column: column),
                                at: Point(column: origin.column + column, row: origin.row + row),
                                style: Style(foreground: image.color, attributes: .placeholder))
                }
            }
        }
        func frame() -> String {
            var output: [UInt8] = []
            renderer.render(buffer, into: &output)
            return String(decoding: output, as: UTF8.self)
        }
        func inlineImage(in text: String) throws -> (header: Substring, png: [UInt8], after: Substring) {
            let start = try #require(text.range(of: "\u{1b}]1337;File="))
            let colon = try #require(text[start.upperBound...].firstIndex(of: ":"))
            let end = try #require(text[colon...].firstIndex(of: "\u{7}"))
            let data = try #require(Data(base64Encoded: String(text[text.index(after: colon)..<end])))
            return (text[start.upperBound..<colon], [UInt8](data), text[text.index(after: end)...])
        }

        // The whole image goes at its top left, and text over one of its cells is written after it.
        show(at: Point(column: 1, row: 1))
        buffer.draw("x", at: Point(column: 2, row: 1))
        let first = frame()
        let whole = try inlineImage(in: first)
        #expect(first.contains("\u{1b}[2;2H"))
        #expect(whole.header == "inline=1;size=\(png.count);width=2;height=2;preserveAspectRatio=0;doNotMoveCursor=1")
        #expect(whole.png == png && whole.after.contains("x"))
        #expect(!first.unicodeScalars.contains { $0.value == 0x10eeee })
        // Scrolled up a row, only its blue half shows, cropped to a PNG of its own.
        buffer.clear()
        show(at: Point(column: 1, row: -1))
        let part = try inlineImage(in: frame())
        #expect(part.header.contains(";width=2;height=1;"))
        #expect(HalfBlocks.pixels(of: part.png, size: Size(columns: 2, rows: 1)) == [blue, blue, blue, blue])
    }

    @Test func throughTmuxKittyCommandsGoInItsPassthrough() {
        let image = TerminalImage(png: Array("png".utf8), size: Size(columns: 1, rows: 1))
        let client = TmuxClient(terminal: "ghostty 1.4.0", features: ["RGB"], passesThrough: true)
        var renderer = Renderer(capabilities: Capabilities(colorDepth: .truecolor).attached(to: client))
        let buffer = Buffer(size: Size(columns: 2, rows: 1))
        buffer.images.insert(image)
        var output: [UInt8] = []
        renderer.render(buffer, into: &output)
        #expect(String(decoding: output, as: UTF8.self).contains(
            "\u{1b}Ptmux;\u{1b}\u{1b}_Ga=T,U=1,f=100,q=2,i=\(image.id),c=1,r=1,m=0;cG5n\u{1b}\u{1b}\\\u{1b}\\"))
    }

    @Test func anImageDrawsAgainAsTheTerminalsCapabilitiesChange() throws {
        let image = TerminalImage(png: try png(width: 1, height: 2, [0xff00_00ff, 0xff00_00ff]), size: Size(columns: 1, rows: 1))
        let host = TestHost(size: Size(columns: 2, rows: 1)) { Image(image) }
        #expect(host.screen == "▀")
        host.setCapabilities(Capabilities(kittyGraphics: true, colorDepth: .truecolor))
        #expect(host.terminal.character(at: .zero)?.unicodeScalars.first?.value == 0x10eeee)
    }

    @Test func withoutKittyGraphicsAnImageIsHalfBlocks() throws {
        // Two cells: red over green on the left, and blue over nothing on the right.
        let image = TerminalImage(png: try png(width: 2, height: 2, [0xff00_00ff, 0xffff_0000, 0xff00_ff00, 0x0000_0000]),
                                  size: Size(columns: 2, rows: 1))
        let host = TestHost(size: Size(columns: 4, rows: 1)) { Image(image) }
        #expect(host.screen == "▀▀")
        #expect(host.terminal.style(at: .zero).foreground == .rgb(255, 0, 0))
        #expect(host.terminal.style(at: .zero).background == .rgb(0, 255, 0))
        #expect(host.terminal.style(at: Point(column: 1, row: 0)).foreground == .rgb(0, 0, 255))
        #expect(host.terminal.style(at: Point(column: 1, row: 0)).background == .default)
    }
}
