import Testing
@testable import Starling

@Suite struct ColumnWidthTests {
    @Test(arguments: [
        ("a", 1), ("é", 1), ("e\u{301}", 1), ("中", 2), ("한", 2), ("\u{1100}\u{1161}\u{11a8}", 2),
        ("✓", 1), ("•", 1), ("─", 1), ("…", 1),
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

    @Test func textTakesItsCharactersColumns() {
        #expect(ColumnWidth.of("hello") == 5)
        #expect(ColumnWidth.of("") == 0)
        #expect(ColumnWidth.of("日本語 ok") == 9)
        #expect(ColumnWidth.of("ship it 🚀") == 10)
        // ASCII that a later scalar joins is measured with it, wherever it is in the text.
        #expect(ColumnWidth.of("cafe\u{301} → 1\u{fe0f}\u{20e3} ok") == 12)
        #expect(ColumnWidth.of("a\r\nb") == 2)
    }

    @Test func scalarTableMatchesThrushs() {
        // A spot check of the generated table against Thrush's rules at each kind of entry.
        #expect(ColumnWidth.of(Unicode.Scalar(0x0301)!) == 0)
        #expect(ColumnWidth.of(Unicode.Scalar(0x200b)!) == 0)
        #expect(ColumnWidth.of(Unicode.Scalar(0x3000)!) == 2)
        #expect(ColumnWidth.of(Unicode.Scalar(0x1f600)!) == 2)
        #expect(ColumnWidth.of(Unicode.Scalar(0x1f1e6)!) == 1)
        #expect(ColumnWidth.of(Unicode.Scalar(0x1f3fb)!) == 2)
        #expect(ColumnWidth.of(Unicode.Scalar(0x2764)!) == 1)
        #expect(ColumnWidth.of(Unicode.Scalar(0xff21)!) == 2)
    }
}
