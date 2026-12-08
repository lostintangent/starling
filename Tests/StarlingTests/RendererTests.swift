import Testing
import Starling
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
        var renderer = Renderer()
        var incremental = terminal(size)
        for frame in 0..<150 {
            if Int.random(in: 0..<25, using: &random) == 0 {
                size = Size(columns: Int.random(in: 1...40, using: &random), rows: Int.random(in: 1...12, using: &random))
                buffer.resize(to: size)
                incremental.resize(to: size)
            }
            for _ in 0..<Int.random(in: 0...6, using: &random) { random.change(buffer) }
            incremental.read(render(buffer, with: &renderer))

            var fresh = Renderer()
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
        var renderer = Renderer()
        #expect(!render(buffer, with: &renderer).isEmpty)
        #expect(render(buffer, with: &renderer).isEmpty)
    }

    @Test func aChangeWritesOnlyItsCellsInsideSynchronizedOutput() {
        let buffer = Buffer(size: Size(columns: 20, rows: 4))
        buffer.draw("hello world", at: Point(column: 0, row: 1))
        var renderer = Renderer()
        _ = render(buffer, with: &renderer)
        buffer.draw("W", at: Point(column: 6, row: 1))
        #expect(String(decoding: render(buffer, with: &renderer), as: UTF8.self) == "\u{1b}[?2026h\u{1b}[5DW\u{1b}[?2026l")
    }

    @Test func erasesRunsOfBlanksRatherThanWritingThem() {
        let buffer = Buffer(size: Size(columns: 30, rows: 1))
        buffer.draw(String(repeating: "x", count: 30), at: .zero)
        var renderer = Renderer(synchronizedOutput: false)
        _ = render(buffer, with: &renderer)
        buffer.clear()
        buffer.draw("x", at: Point(column: 29, row: 0))
        #expect(String(decoding: render(buffer, with: &renderer), as: UTF8.self) == "\u{1b}[H\u{1b}[29X")
    }

    @Test func bringsColorsDownToTheTerminalsDepth() {
        let buffer = Buffer(size: Size(columns: 4, rows: 1))
        buffer.draw("a", at: .zero, style: Style(foreground: .rgb(255, 0, 0), attributes: .bold))
        var palette = Renderer(colorDepth: .palette, synchronizedOutput: false)
        #expect(String(decoding: render(buffer, with: &palette), as: UTF8.self).contains("\u{1b}[0;1;38;5;196ma"))
        var ansi = Renderer(colorDepth: .ansi, synchronizedOutput: false)
        #expect(String(decoding: render(buffer, with: &ansi), as: UTF8.self).contains("\u{1b}[0;1;91ma"))
        var none = Renderer(colorDepth: .none, synchronizedOutput: false)
        #expect(String(decoding: render(buffer, with: &none), as: UTF8.self).contains("\u{1b}[0;1ma"))
    }

    @Test func showsTheCursorWhereTheBufferPutsIt() {
        let buffer = Buffer(size: Size(columns: 10, rows: 3))
        buffer.cursor = Cursor(position: Point(column: 4, row: 2))
        var renderer = Renderer()
        var terminal = terminal(buffer.size)
        terminal.read(render(buffer, with: &renderer))
        #expect(terminal.cursorPosition == Point(column: 4, row: 2))
        #expect(terminal.isCursorVisible)
        #expect(terminal.cursorShape == .bar)
        buffer.cursor = nil
        terminal.read(render(buffer, with: &renderer))
        #expect(!terminal.isCursorVisible)
    }

    @Test func linksOpenAndCloseAroundTheirCells() {
        let buffer = Buffer(size: Size(columns: 10, rows: 1))
        buffer.draw("docs", at: Point(column: 2, row: 0), style: Style(link: "https://toy.box/\u{1b}docs"))
        var renderer = Renderer(synchronizedOutput: false)
        let text = String(decoding: render(buffer, with: &renderer), as: UTF8.self)
        #expect(text.contains("\u{1b}]8;;https://toy.box/docs\u{1b}\\docs\u{1b}]8;;\u{1b}\\"))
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
