import Testing
import Starling

@Suite struct CanvasTests {
    @Test func drawsTextAndReturnsTheColumnAfterIt() {
        let canvas = Canvas(size: Size(columns: 10, rows: 2))
        #expect(canvas.draw("hi 中", at: Point(column: 1, row: 0)) == 6)
        #expect(canvas.text(ofRow: 0) == " hi 中    ")
        #expect(canvas.character(at: Point(column: 5, row: 0)) == nil)
    }

    @Test func clipsTextAndBlanksAWideCharacterThatWouldCrossTheEdge() {
        let canvas = Canvas(size: Size(columns: 6, rows: 1))
        canvas.draw("ab中中", at: Point(column: 1, row: 0), clip: Rect(column: 0, row: 0, columns: 4, rows: 1))
        #expect(canvas.text(ofRow: 0) == " ab   ")
        canvas.draw("中x", at: Point(column: -1, row: 0))
        #expect(canvas.text(ofRow: 0) == " xb   ")
    }

    @Test func overwritingHalfAWideCharacterBlanksItsOtherHalf() {
        let canvas = Canvas(size: Size(columns: 6, rows: 1))
        canvas.draw("中文字", at: .zero)
        canvas.draw("x", at: Point(column: 1, row: 0))
        canvas.draw("y", at: Point(column: 2, row: 0))
        #expect(canvas.text(ofRow: 0) == " xy 字")
        canvas.draw("中", at: Point(column: 3, row: 0))
        #expect(canvas.text(ofRow: 0) == " xy中 ")
    }

    @Test func dropsControlsAndCharactersThatWouldJoinAnother() {
        let canvas = Canvas(size: Size(columns: 6, rows: 1))
        #expect(canvas.draw("a\u{1b}[31m", at: .zero) == 5)
        #expect(canvas.draw("\u{301}é", at: Point(column: 5, row: 0)) == 6)
        #expect(canvas.text(ofRow: 0) == "a[31mé")
    }

    @Test func fillsKeepStyleAndClipToTheCanvas() {
        let canvas = Canvas(size: Size(columns: 4, rows: 2))
        let wash = Style(background: .rgb(40, 40, 40))
        canvas.fill(Rect(column: 2, row: 1, columns: 5, rows: 5), style: wash)
        #expect(canvas.style(at: Point(column: 3, row: 1)) == wash)
        #expect(canvas.style(at: Point(column: 1, row: 1)) == .plain)
    }
}
