import Testing
@testable import Starling
import StarlingTesting

@Suite struct RendererTests {
    /// A terminal as Starling leaves it once it's taken over, with autowrap off.
    private func terminal(_ size: Size) -> TestTerminal {
        var terminal = TestTerminal(size: size)
        terminal.read(Array("\u{1b}[?7l".utf8))
        return terminal
    }

    private func render(_ buffer: Buffer, with renderer: inout Renderer) -> [UInt8] {
        var output: [UInt8] = []
        renderer.render(buffer, into: &output)
        return output
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6, 7, 8])
    func applyingEachDiffShowsWhatAFullRedrawShows(seed: UInt64) {
        var random = SeededRandom(seed: seed)
        var size = Size(columns: Int.random(in: 1...40, using: &random), rows: Int.random(in: 1...12, using: &random))
        let buffer = Buffer(size: size)
        // Half the seeds play a terminal with left and right margins, which scrolls bands narrower than the screen.
        let margins = seed.isMultiple(of: 2)
        let capabilities = Capabilities(synchronizedOutput: true, leftRightMargins: margins, colorDepth: .truecolor)
        var renderer = Renderer(capabilities: capabilities)
        var incremental = terminal(size)
        var band = Band(size: size, using: &random)
        for frame in 0..<150 {
            if Int.random(in: 0..<25, using: &random) == 0 {
                size = Size(columns: Int.random(in: 1...40, using: &random), rows: Int.random(in: 1...12, using: &random))
                buffer.resize(to: size)
                incremental.resize(to: size)
                band = Band(size: size, using: &random)
            }
            for _ in 0..<Int.random(in: 0...6, using: &random) { random.change(buffer) }
            // Most frames move the band, as a transcript following its newest message moves.
            if Int.random(in: 0..<3, using: &random) > 0 { band.scroll(buffer, using: &random) }
            incremental.read(render(buffer, with: &renderer))

            var fresh = Renderer(capabilities: capabilities)
            var full = terminal(size)
            full.read(render(buffer, with: &fresh))
            #expect(incremental.looksLike(full), "seed \(seed), frame \(frame)")
            #expect(incremental.firstDifference(from: buffer) == nil, "seed \(seed), frame \(frame)")
            // A cursor outside the buffer hides.
            let cursor = buffer.cursor.flatMap { buffer.bounds.contains($0.position) ? $0 : nil }
            #expect(incremental.isCursorVisible == (cursor != nil), "seed \(seed), frame \(frame)")
            if let cursor { #expect(incremental.cursorPosition == cursor.position, "seed \(seed), frame \(frame)") }
            #expect(!incremental.isSynchronizing)
        }
    }

    @Test func anUnchangedFrameWritesNothing() {
        let buffer = Buffer(size: Size(columns: 20, rows: 4))
        buffer.draw("hello", at: .zero, style: Style(foreground: .palette(3)))
        var renderer = Renderer(capabilities: Capabilities(synchronizedOutput: true, colorDepth: .truecolor))
        #expect(!render(buffer, with: &renderer).isEmpty)
        #expect(render(buffer, with: &renderer).isEmpty)
    }

    @Test func aChangeWritesOnlyItsCellsInsideSynchronizedOutput() {
        let buffer = Buffer(size: Size(columns: 20, rows: 4))
        buffer.draw("hello world", at: Point(column: 0, row: 1))
        var renderer = Renderer(capabilities: Capabilities(synchronizedOutput: true, colorDepth: .truecolor))
        _ = render(buffer, with: &renderer)
        buffer.draw("W", at: Point(column: 6, row: 1))
        #expect(String(decoding: render(buffer, with: &renderer), as: UTF8.self) == "\u{1b}[?2026h\u{1b}[5DW\u{1b}[?2026l")
    }

    @Test func erasesRunsOfBlanksRatherThanWritingThem() {
        let buffer = Buffer(size: Size(columns: 30, rows: 1))
        buffer.draw(String(repeating: "x", count: 30), at: .zero)
        var renderer = Renderer(capabilities: Capabilities(colorDepth: .truecolor))
        _ = render(buffer, with: &renderer)
        buffer.clear()
        buffer.draw("x", at: Point(column: 29, row: 0))
        #expect(String(decoding: render(buffer, with: &renderer), as: UTF8.self) == "\u{1b}[H\u{1b}[29X")
    }

    @Test func bringsColorsDownToTheTerminalsDepth() {
        let buffer = Buffer(size: Size(columns: 4, rows: 1))
        buffer.draw("a", at: .zero, style: Style(foreground: .rgb(255, 0, 0), attributes: .bold))
        var palette = Renderer(capabilities: Capabilities(colorDepth: .palette))
        #expect(String(decoding: render(buffer, with: &palette), as: UTF8.self).contains("\u{1b}[0;1;38;5;196ma"))
        var ansi = Renderer(capabilities: Capabilities(colorDepth: .ansi))
        #expect(String(decoding: render(buffer, with: &ansi), as: UTF8.self).contains("\u{1b}[0;1;91ma"))
        var none = Renderer(capabilities: Capabilities(colorDepth: .none))
        #expect(String(decoding: render(buffer, with: &none), as: UTF8.self).contains("\u{1b}[0;1ma"))
    }

    @Test func showsTheCursorWhereTheBufferPutsIt() {
        let buffer = Buffer(size: Size(columns: 10, rows: 3))
        buffer.cursor = Cursor(position: Point(column: 4, row: 2))
        var renderer = Renderer(capabilities: Capabilities(synchronizedOutput: true, colorDepth: .truecolor))
        var terminal = terminal(buffer.size)
        terminal.read(render(buffer, with: &renderer))
        #expect(terminal.cursorPosition == Point(column: 4, row: 2))
        #expect(terminal.isCursorVisible)
        #expect(terminal.cursorShape == .bar)
        buffer.cursor = nil
        terminal.read(render(buffer, with: &renderer))
        #expect(!terminal.isCursorVisible)
    }

    @Test func aBandThatMovedUpScrollsAndWritesOnlyWhatCameIntoView() {
        let size = Size(columns: 30, rows: 10)
        let buffer = Buffer(size: size)
        // A pane on the left, and a transcript beside it whose lines move up one as a message arrives.
        func draw(lines: Range<Int>) {
            for row in 0..<size.rows { buffer.draw("list \(row)", at: Point(column: 0, row: row)) }
            for (row, line) in lines.enumerated() {
                buffer.fill(Rect(column: 10, row: row, columns: 20, rows: 1))
                let letter = Character(Unicode.Scalar(UInt8(ascii: "a") + UInt8(line)))
                buffer.draw("\(line) " + String(repeating: letter, count: 17), at: Point(column: 10, row: row))
            }
        }
        for margins in [true, false] {
            var renderer = Renderer(capabilities: Capabilities(leftRightMargins: margins, colorDepth: .truecolor))
            var shown = terminal(size)
            draw(lines: 0..<10)
            shown.read(render(buffer, with: &renderer))
            draw(lines: 1..<11)
            let output = render(buffer, with: &renderer)
            shown.read(output)
            #expect(shown.firstDifference(from: buffer) == nil)
            let text = String(decoding: output, as: UTF8.self)
            if margins {
                #expect(text.contains("\u{1b}[?69h\u{1b}[11;30s\u{1b}[1;10r\u{1b}[10;11H\n\u{1b}[r\u{1b}[s\u{1b}[?69l"))
                // The scroll and the line that came into view, rather than ten lines.
                #expect(output.count < 90)
            } else {
                // Scrolling the whole width would drag the pane along, so it draws the transcript again.
                #expect(!text.contains("\u{1b}[r"))
            }
        }
    }

    @Test func linksOpenAndCloseAroundTheirCells() {
        let buffer = Buffer(size: Size(columns: 10, rows: 1))
        buffer.draw("docs", at: Point(column: 2, row: 0), style: Style(link: "https://toy.box/\u{1b}docs"))
        var renderer = Renderer(capabilities: Capabilities(colorDepth: .truecolor))
        let text = String(decoding: render(buffer, with: &renderer), as: UTF8.self)
        #expect(text.contains("\u{1b}]8;;https://toy.box/docs\u{1b}\\docs\u{1b}]8;;\u{1b}\\"))
    }
}

/// A band of lines that moves up and down within its rows and columns, as a transcript does, with an image's
/// placeholder cells among them, since those have to move with their cells too.
private struct Band {
    let area: Rect
    var offset = 0
    var lines: [Int: (text: String, style: Style)] = [:]

    init(size: Size, using random: inout SeededRandom) {
        let columns = Int.random(in: 1...max(1, size.columns), using: &random)
        let rows = Int.random(in: 1...max(1, size.rows), using: &random)
        area = Rect(column: Int.random(in: 0...(size.columns - columns), using: &random),
                    row: Int.random(in: 0...(size.rows - rows), using: &random), columns: columns, rows: rows)
    }

    mutating func scroll(_ buffer: Buffer, using random: inout SeededRandom) {
        guard buffer.bounds.intersection(area) == area else { return }
        offset += [-3, -1, 1, 1, 1, 2, 4].randomElement(using: &random)!
        for row in 0..<area.size.rows {
            let index = offset + row
            if lines[index] == nil { lines[index] = Self.line(index, using: &random) }
            let line = lines[index]!
            buffer.fill(Rect(column: area.minColumn, row: area.minRow + row, columns: area.size.columns, rows: 1))
            buffer.draw(line.text, at: Point(column: area.minColumn, row: area.minRow + row), style: line.style, clip: area)
        }
    }

    private static let image = TerminalImage(png: [], size: Size(columns: 3, rows: 1))

    private static func line(_ index: Int, using random: inout SeededRandom) -> (text: String, style: Style) {
        if Int.random(in: 0..<5, using: &random) == 0 {
            let cells = (0..<3).map { image.placeholder(row: 0, column: $0) }.joined()
            return (cells, Style(foreground: image.color, attributes: .placeholder))
        }
        let words = ["line", "\(index)", "中文", "😀", "of", "the", "transcript", "✓"]
        let text = (0..<Int.random(in: 1...5, using: &random)).map { _ in words.randomElement(using: &random)! }
        return (text.joined(separator: " "), Style(foreground: .palette(UInt8(abs(index) % 8))))
    }
}

/// SplitMix64, so a failing seed fails the same way every run.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58_476d_1ce4_e5b9
        value = (value ^ (value >> 27)) &* 0x94d0_49bb_1331_11eb
        return value ^ (value >> 31)
    }

    private static let pieces: [String] = [
        "a", "b", "Z", " ", "  ", "hello", "中", "文字", "😀", "👩\u{200d}💻", "🇺🇸", "é", "e\u{301}", "❤\u{fe0f}", "❤",
        "─", "•", "\t", "✓", "🇺",
    ]

    private mutating func color() -> Color {
        switch Int.random(in: 0..<4, using: &self) {
        case 0: .default
        case 1: .palette(UInt8.random(in: 0...15, using: &self))
        case 2: .palette(UInt8.random(in: 16...255, using: &self))
        default: .rgb(UInt8.random(in: 0...255, using: &self), 40, 80)
        }
    }

    private mutating func style() -> Style {
        Style(foreground: color(), background: Int.random(in: 0..<3, using: &self) == 0 ? color() : .default,
              attributes: Style.Attributes(rawValue: UInt8.random(in: 0...63, using: &self) & (Bool.random(using: &self) ? 0 : 0x3f)),
              link: Int.random(in: 0..<10, using: &self) == 0 ? "https://toy.box/\(Int.random(in: 0..<3, using: &self))" : nil)
    }

    /// Makes one random change to a buffer: text, a fill, a clear or a cursor.
    mutating func change(_ buffer: Buffer) {
        let size = buffer.size
        let point = Point(column: Int.random(in: -2...size.columns, using: &self),
                          row: Int.random(in: 0..<max(1, size.rows), using: &self))
        switch Int.random(in: 0..<10, using: &self) {
        case 0:
            buffer.fill(Rect(origin: point, size: Size(columns: Int.random(in: 0...20, using: &self),
                                                         rows: Int.random(in: 0...4, using: &self))), style: style())
        case 1:
            if Int.random(in: 0..<4, using: &self) == 0 { buffer.clear() }
        case 2:
            buffer.cursor = Bool.random(using: &self) ? nil : Cursor(position: Point(column: max(0, point.column), row: point.row),
                                                                     shape: [.bar, .block, .underline].randomElement(using: &self)!)
        default:
            let text = (0..<Int.random(in: 1...6, using: &self)).map { _ in Self.pieces.randomElement(using: &self)! }.joined()
            buffer.draw(text, at: point, style: style())
        }
    }
}
