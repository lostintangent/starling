import Foundation
import Testing
@testable import Starling
import StarlingTesting

@MainActor
@Suite struct ImageTests {
    private let png: [UInt8] = Array("not really a png, but bytes all the same".utf8)

    @Test func base64MatchesTheStandard() {
        #expect(String(decoding: Base64.encode(Array("Ma".utf8)), as: UTF8.self) == "TWE=")
        #expect(String(decoding: Base64.encode(Array("Man".utf8)), as: UTF8.self) == "TWFu")
        #expect(String(decoding: Base64.encode(Array("M".utf8)), as: UTF8.self) == "TQ==")
    }

    @Test func anImageIsSentOnceThenShownByItsPlaceholders() {
        let image = TerminalImage(png: png, size: Size(columns: 3, rows: 2))
        let host = TestHost(size: Size(columns: 6, rows: 2)) { HStack { Image(image); Text("ok") } }
        // The placeholder cells carry the image's id in their ink, each a cell wide.
        let id = image.id
        let ink = host.terminal.style(at: Point(column: 1, row: 1)).foreground
        #expect(ink == .rgb(UInt8(truncatingIfNeeded: id >> 16), UInt8(truncatingIfNeeded: id >> 8), UInt8(truncatingIfNeeded: id)))
        #expect(host.terminal.character(at: Point(column: 2, row: 1))?.unicodeScalars.first?.value == 0x10eeee)
        #expect(host.screen.contains("ok"))
    }

    @Test func theTransmissionPlacesTheImageForPlaceholdersAndChunksIt() {
        let big = TerminalImage(png: [UInt8](repeating: 7, count: 6000), size: Size(columns: 3, rows: 2))
        let text = String(decoding: big.transmission, as: UTF8.self)
        #expect(text.hasPrefix("\u{1b}_Ga=T,U=1,f=100,q=2,i=\(big.id),c=3,r=2,m=1;"))
        #expect(text.components(separatedBy: "\u{1b}_G").count == 3)
        #expect(text.hasSuffix("\u{1b}\\") && text.contains("\u{1b}_Gm=0;"))
    }

    @Test func theRendererSendsAnImageBeforeItsFirstFrameOnly() {
        let image = TerminalImage(png: png, size: Size(columns: 2, rows: 1))
        let buffer = Buffer(size: Size(columns: 4, rows: 1))
        var renderer = Renderer(colorDepth: .palette, synchronizedOutput: false)
        buffer.images.insert(image)
        buffer.draw(image.placeholder(row: 0, column: 0), at: .zero, style: Style(foreground: image.color, attributes: .placeholder))
        var first: [UInt8] = []
        renderer.render(buffer, into: &first)
        let text = String(decoding: first, as: UTF8.self)
        #expect(text.contains("\u{1b}_Ga=T"))
        // A placeholder's ink is written exactly even when the terminal draws only 256 colors.
        #expect(text.contains(";38;2;"))
        buffer.images.insert(image)
        buffer.draw("x", at: Point(column: 3, row: 0))
        var second: [UInt8] = []
        renderer.render(buffer, into: &second)
        #expect(!String(decoding: second, as: UTF8.self).contains("\u{1b}_G"))
    }

    @Test func thePlaceholderCharacterTakesOneCell() {
        let image = TerminalImage(png: png, size: Size(columns: 1, rows: 1))
        #expect(ColumnWidth.of(Character(image.placeholder(row: 1, column: 2))) == 1)
    }
}
