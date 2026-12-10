import Testing
@testable import Starling

@Suite struct ColumnWidthTests {
    @Test(arguments: [
        ("a", 1), ("é", 1), ("e\u{301}", 1), ("中", 2), ("한", 2), ("\u{1100}\u{1161}\u{11a8}", 2),
        ("✓", 1), ("•", 1), ("─", 1), ("…", 1), ("\u{3000}", 2), ("\u{ff21}", 2), ("\u{200b}", 0),
        // Narrow emoji take one column until a variation selector 16 asks for the emoji.
        ("❤", 1), ("❤\u{fe0f}", 2), ("1\u{fe0f}\u{20e3}", 2),
        // Emoji in U+1F000 to U+1FFFF are wide, and joined sequences, flags and skin tones are one wide character.
        ("😀", 2), ("🫠", 2), ("👍🏽", 2), ("👩\u{200d}💻", 2), ("👨\u{200d}👩\u{200d}👧\u{200d}👦", 2), ("🇺🇸", 2),
        // A lone regional indicator is narrow until it pairs, and a lone skin tone is wide.
        ("🇺", 1), ("🏽", 2),
        // Controls take no columns, so a buffer never prints them.
        ("\u{1b}", 0), ("\t", 0), ("\r\n", 0), ("\u{85}", 0),
    ] as [(Character, Int)])
    func characterTakesItsColumns(character: Character, columns: Int) {
        #expect(ColumnWidth.of(character) == columns)
    }

    @Test func textReadFromItsBytesMeasuresAndBreaksAsItsCharactersDo() {
        // Pieces that join what's before or after them, or end a line, beside ones that never do.
        let pieces = ["a", " ", "\r\n", "\n", "\r", "\u{85}", "\u{2028}", "\t", "é", "e\u{301}", "\u{301}", "日", "本",
                      "か", "\u{3099}", "カ", "─", "·", "ﬁ", "🚀", "👍🏽", "\u{1f3fd}", "🇯🇵", "\u{1f1ef}", "❤️", "\u{fe0f}",
                      "👩‍💻", "\u{200d}", "\u{600}", "1", "\u{ac00}", "\u{11a8}", "\u{1100}", "\u{1161}", "क", "\u{94d}", "ष"]
        var seed: UInt64 = 42
        func random(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % bound
        }
        for _ in 0..<2000 {
            let text = (0..<(1 + random(10))).map { _ in pieces[random(pieces.count)] }.joined()
            #expect(ColumnWidth.of(text) == text.reduce(0) { $0 + ColumnWidth.of($1) }, "\(text.unicodeScalars.map(\.value))")
            // A line that a newline ends doesn't keep the spaces before it.
            var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            for index in lines.indices.dropLast() { while lines[index].last == " " { lines[index].removeLast() } }
            #expect(text.wrapped(toWidth: 1000) == lines, "\(text.unicodeScalars.map(\.value))")
        }
    }

    @Test func textTakesItsCharactersColumns() {
        #expect(ColumnWidth.of("hello") == 5)
        #expect(ColumnWidth.of("") == 0)
        #expect(ColumnWidth.of("日本語 ok") == 9)
        #expect(ColumnWidth.of("ship it 🚀") == 10)
        // ASCII that a later scalar joins is measured with it, wherever it is in the text.
        #expect(ColumnWidth.of("cafe\u{301} → 1\u{fe0f}\u{20e3} ok") == 12)
        #expect(ColumnWidth.of("a\r\nb") == 2)
    }
}
