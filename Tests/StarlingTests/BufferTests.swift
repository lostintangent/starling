import Testing
@testable import Starling

@Suite struct BufferTests {
    @Test func drawsTextAndReturnsTheColumnAfterIt() {
        let buffer = Buffer(size: Size(columns: 10, rows: 2))
        #expect(buffer.draw("hi 中", at: Point(column: 1, row: 0)) == 6)
        #expect(buffer.text(ofRow: 0) == " hi 中    ")
        #expect(buffer.character(at: Point(column: 5, row: 0)) == nil)
    }

    @Test func clipsTextAndBlanksAWideCharacterThatWouldCrossTheEdge() {
        let buffer = Buffer(size: Size(columns: 6, rows: 1))
        buffer.draw("ab中中", at: Point(column: 1, row: 0), clip: Rect(column: 0, row: 0, columns: 4, rows: 1))
        #expect(buffer.text(ofRow: 0) == " ab   ")
        buffer.draw("中x", at: Point(column: -1, row: 0))
        #expect(buffer.text(ofRow: 0) == " xb   ")
    }

    @Test func overwritingHalfAWideCharacterBlanksItsOtherHalf() {
        let buffer = Buffer(size: Size(columns: 6, rows: 1))
        buffer.draw("中文字", at: .zero)
        buffer.draw("x", at: Point(column: 1, row: 0))
        buffer.draw("y", at: Point(column: 2, row: 0))
        #expect(buffer.text(ofRow: 0) == " xy 字")
        buffer.draw("中", at: Point(column: 3, row: 0))
        #expect(buffer.text(ofRow: 0) == " xy中 ")
    }

    @Test func dropsControlsAndCharactersThatWouldJoinAnother() {
        let buffer = Buffer(size: Size(columns: 6, rows: 1))
        #expect(buffer.draw("a\u{1b}[31m", at: .zero) == 5)
        #expect(buffer.draw("\u{301}é", at: Point(column: 5, row: 0)) == 6)
        #expect(buffer.text(ofRow: 0) == "a[31mé")
    }

    @Test func asciiAfterOtherCharactersStillJoinsWhatFollowsIt() {
        let buffer = Buffer(size: Size(columns: 12, rows: 1))
        #expect(buffer.draw("ok 中 cafe\u{301}!", at: .zero) == 11)
        #expect(buffer.text(ofRow: 0) == "ok 中 cafe\u{301}! ")
        #expect(buffer.character(at: Point(column: 9, row: 0)) == "e\u{301}")
    }

    @Test func compactingKeepsWhatTheScreenShowsUntilItsTablesDouble() {
        let buffer = Buffer(size: Size(columns: 100, rows: 50))
        func paint(_ shade: UInt8) {
            for index in 0..<5000 {
                buffer.draw("x", at: Point(column: index % 100, row: index / 100),
                            style: Style(foreground: .rgb(UInt8(index % 256), UInt8(index / 256), shade)))
            }
        }
        var front: [Cell] = []
        paint(0)
        #expect(buffer.compact(alongside: &front) && buffer.styles.count == 5001)
        // A screen that needs every style it has isn't compacted again each frame.
        #expect(!buffer.compact(alongside: &front))
        paint(1)
        paint(2)
        // Colors that keep changing are dropped once the tables double.
        #expect(buffer.compact(alongside: &front) && buffer.styles.count == 5001)
    }

    @Test func fillsKeepStyleAndClipToTheBuffer() {
        let buffer = Buffer(size: Size(columns: 4, rows: 2))
        let wash = Style(background: .rgb(40, 40, 40))
        buffer.fill(Rect(column: 2, row: 1, columns: 5, rows: 5), style: wash)
        #expect(buffer.style(at: Point(column: 3, row: 1)) == wash)
        #expect(buffer.style(at: Point(column: 1, row: 1)) == .plain)
    }
}
