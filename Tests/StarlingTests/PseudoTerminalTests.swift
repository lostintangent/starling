import Testing
@testable import Starling
import StarlingTesting

@Suite struct PseudoTerminalTests {
    @Test(arguments: [
        Key("a"), Key("N"), Key("n", .alt), Key("n", [.alt, .shift]), Key("k", .control), Key(" ", .control),
        Key(.enter), Key(.enter, .alt), Key(.tab), Key(.tab, .shift), Key(.backspace), Key(.backspace, .control),
        Key(.escape), Key(.up), Key(.up, .alt), Key(.left, .control), Key(.home), Key(.end, .shift), Key(.delete),
        Key(.pageDown, .control), Key(.insert), Key(.function(1)), Key(.function(3), .control), Key(.function(12)),
    ])
    func aKeyItTypesDecodesAsTheSameKey(key: Key) {
        var decoder = InputDecoder()
        var inputs: [Input] = []
        decoder.decode(key.legacyBytes, into: &inputs)
        decoder.flush(into: &inputs)
        #expect(inputs.compactMap { if case .event(.key(let key)) = $0 { key } else { nil } } == [key])
    }

    @Test func runsAProgramThatReadsWhatItTypesAndDrawsWholeFrames() async throws {
        // In the terminal's cooked mode, a line arrives at Enter and ⌃D ends the input.
        let script = #"IFS= read -r line; printf '\033[?2026hyou typed %s\033[?2026l' "$line"; read -r line; exit 3"#
        let terminal = try PseudoTerminal("/bin/sh", arguments: ["-c", script], size: Size(columns: 40, rows: 4))
        try await terminal.type("hello")
        try await terminal.press(.enter)
        try await terminal.wait(for: "you typed hello")
        #expect(try await terminal.quit(with: Key("d", .control)) == 3)
    }

    @Test func aResizeReachesTheProgramThroughItsControllingTerminal() async throws {
        // The trap runs only if SIGWINCH reaches the shell, unblocked, and stty reads the size from the terminal.
        let script = "trap 'stty size' WINCH; echo ready; while :; do sleep 0.05; done"
        let terminal = try PseudoTerminal("/bin/sh", arguments: ["-c", script], size: Size(columns: 40, rows: 4))
        try await terminal.wait(for: "ready")
        try await terminal.resize(to: Size(columns: 60, rows: 20))
        try await terminal.wait(for: "20 60")
    }

    @Test func showsACharacterThatArrivesSplitAcrossReads() {
        // The pty hands over a program's output in whatever pieces it holds, which can end partway through a character.
        var terminal = TestTerminal(size: Size(columns: 10, rows: 1))
        for byte in "⏎ send 🏃".utf8 { terminal.read([byte]) }
        #expect(terminal.text(ofRow: 0) == "⏎ send 🏃 ")
    }

    @Test func findsTextByTheCellItStartsIn() {
        var terminal = TestTerminal(size: Size(columns: 16, rows: 2))
        terminal.read(Array("🏃 run\r\nrun 🏃 run".utf8))
        #expect(terminal.point(of: "run") == Point(column: 3, row: 0))
        #expect(terminal.points(of: "run") == [Point(column: 3, row: 0), Point(column: 0, row: 1), Point(column: 7, row: 1)])
        #expect(terminal.point(of: "walk") == nil)
    }

    @Test func followsTheCharacterSetsTmuxDrawsWith() {
        // tmux names G0 as ASCII before most of what it writes, and where it can't count on UTF-8, it draws lines in
        // DEC's special graphics, through G0 or through G1 and SO.
        var terminal = TestTerminal(size: Size(columns: 12, rows: 1))
        terminal.read(Array("\u{1b}(Bok \u{1b}(0lqk\u{1b}(B \u{1b})0\u{0e}x\u{0f}x".utf8))
        #expect(terminal.text(ofRow: 0) == "ok ┌─┐ │x   ")
    }
}
