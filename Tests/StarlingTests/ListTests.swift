import Observation
import Testing
import Starling
import StarlingTesting

@MainActor
@Observable
private final class Growing {
    var rows = ["row 1", "row 2"]
}

@MainActor
@Observable
private final class Picking {
    var selected: String?
    let focus = Focus("list")
}

@MainActor
@Suite struct ListTests {
    private let rows = (1...500).map { "row \($0)" }

    @Test func aSelectionStepsOverRowsItCantSelectAndStaysInView() {
        let model = Picking()
        // Every fifth row is a heading, which can't be selected.
        let host = TestHost(size: Size(columns: 12, rows: 4)) {
            List(rows, id: \.self, selection: Bindable(model).selected) { row in
                Text(row == model.selected ? "> \(row)" : row).selectionDisabled(row.hasSuffix("5"))
            }
            .focused(model.focus, equals: "list")
        }
        host.press(Key(.down))
        #expect(model.selected == "row 1")
        for _ in 0..<4 { host.press(Key("j")) }
        #expect(model.selected == "row 6")
        host.advance(by: .milliseconds(300))
        #expect(host.screen == "row 3\nrow 4\nrow 5\n> row 6")
        // A page is the list's height less a line, to the nearest row it can select.
        host.press(Key(.pageDown))
        #expect(model.selected == "row 9")
        host.press(Key(.up))
        #expect(model.selected == "row 8")
        // A selection the app puts on a row the list can't select stays, and the keys step from it.
        model.selected = "row 15"
        host.advance(by: .milliseconds(300))
        #expect(host.screen.hasSuffix("> row 15"))
        host.press(Key(.down))
        #expect(model.selected == "row 16")
        host.advance(by: .milliseconds(300))
        host.click(at: Point(column: 1, row: 1))
        #expect(model.selected == "row 14")
        // At either end, the selection stays where it is.
        model.selected = "row 1"
        host.press(Key(.up))
        #expect(model.selected == "row 1")
    }

    @Test func aRowsTagIsItsSelectionAndAForEachRowsIDIsItsOwn() {
        let model = Picking()
        let host = TestHost(size: Size(columns: 12, rows: 4)) {
            List(selection: Bindable(model).selected) {
                Text("Home").tag("home")
                Text("Channels").selectionDisabled()
                ForEach(["design", "build"], id: \.self) { Text($0) }
                if model.focus.current == "list" { Text("Archive").tag("archive") }
            }
            .focused(model.focus, equals: "list")
        }
        host.press(Key(.down))
        #expect(model.selected == "home")
        host.press(Key(.down))
        #expect(model.selected == "design")
        // A tag inside an `if` counts too.
        host.press(Key(.down))
        host.press(Key(.down))
        #expect(model.selected == "archive")
        host.click(at: Point(column: 1, row: 0))
        #expect(model.selected == "home")
    }

    @Test func buildsOnlyTheRowsAroundWhereItShows() {
        var built = 0
        let rows = rows
        let host = TestHost(size: Size(columns: 12, rows: 4)) {
            List(rows, id: \.self) { row in
                built += 1
                return Text(row)
            }
        }
        #expect(host.screen == "row 1\nrow 2\nrow 3\nrow 4")
        #expect(built < 20)
    }

    @Test func aListThatStartsShortKeepsToTheEndItStartedAtAsItGrows() {
        let model = Growing()
        let top = ScrollPosition(), bottom = ScrollPosition(edge: .bottom)
        let host = TestHost(size: Size(columns: 25, rows: 3)) {
            HStack(spacing: 1) {
                List(model.rows, id: \.self) { Text($0) }.scrollPosition(top).frame(width: 12)
                List(model.rows, id: \.self) { Text($0) }.scrollPosition(bottom).frame(width: 12)
            }
        }
        #expect(host.screen == "row 1        row 1\nrow 2        row 2")
        model.rows = Array(rows.prefix(6))
        host.advance(by: .milliseconds(300))
        #expect(host.screen == "row 1        row 4\nrow 2        row 5\nrow 3        row 6")
        // At its end, it follows the rows that come.
        model.rows.append("row 7")
        host.advance(by: .milliseconds(300))
        #expect(host.screen == "row 1        row 5\nrow 2        row 6\nrow 3        row 7")
    }

    @Test func theWheelReachesAListThroughTheEmptySpaceOfAnOverlay() {
        let position = ScrollPosition()
        let rows = rows
        var taps = 0
        let host = TestHost(size: Size(columns: 12, rows: 3)) {
            ZStack {
                List(rows, id: \.self) { Text($0) }.scrollPosition(position)
                // A pill on the last row, over the list, as a transcript's is.
                VStack {
                    Spacer()
                    HStack { Spacer(); Text("↓ new").onTapGesture { taps += 1 } }
                }
            }
        }
        host.scroll(.down, at: Point(column: 1, row: 1))
        #expect(host.screen == "row 4\nrow 5\nrow 6  ↓ new")
        host.click(at: Point(column: 9, row: 2))
        #expect(taps == 1)
    }

    @Test func theWheelAndScrollPositionMoveIt() {
        let position = ScrollPosition()
        let rows = rows
        let host = TestHost(size: Size(columns: 12, rows: 3)) {
            List(rows, id: \.self) { Text($0) }.scrollPosition(position)
        }
        // The wheel lands in the frame it arrives in, even while a page is still springing.
        position.scroll(by: 2)
        _ = host.screen
        host.scroll(.down, at: Point(column: 1, row: 1))
        #expect(host.screen == "row 6\nrow 7\nrow 8")
        host.scroll(.up, at: Point(column: 1, row: 1))
        #expect(host.screen == "row 3\nrow 4\nrow 5")
        position.scroll(by: -2)
        host.advance(by: .milliseconds(300))
        host.scroll(.down, at: Point(column: 1, row: 1))
        #expect(host.screen == "row 4\nrow 5\nrow 6")
        #expect(position.id == AnyHashable("row 4"))
        position.scrollTo(id: "row 100")
        #expect(host.screen == "row 98\nrow 99\nrow 100")
        position.scrollTo(edge: .bottom)
        #expect(host.screen == "row 498\nrow 499\nrow 500")
        #expect(position.isAtEnd)
        position.scroll(by: -1000)
        #expect(host.screen == "row 1\nrow 2\nrow 3")
    }

    @Test func scrollingSpringsToItsPlaceInWholeRows() {
        let position = ScrollPosition()
        let rows = rows
        var built = 0
        let host = TestHost(size: Size(columns: 12, rows: 3)) {
            List(rows, id: \.self) { row in
                let _ = built += 1
                Text(row)
            }
            .scrollPosition(position)
        }
        _ = host.screen
        position.scroll(by: 3)
        // Where the list is scrolled moves at once, and what shows follows it.
        #expect(host.screen != "row 4\nrow 5\nrow 6")
        #expect(position.id == AnyHashable("row 4"))
        // The spring moves the rows the scroll built, without building them again.
        built = 0
        host.advance(by: .milliseconds(300))
        #expect(host.screen == "row 4\nrow 5\nrow 6")
        #expect(host.nextDeadline == nil && built == 0)
    }

    @Test func aRowCanChooseBetweenViews() {
        let host = TestHost(size: Size(columns: 12, rows: 3)) {
            List(1...3, id: \.self) { number in
                if number.isMultiple(of: 2) { Text("even \(number)") } else { Text("odd \(number)").bold() }
            }
        }
        #expect(host.screen == "odd 1\neven 2\nodd 3")
    }

    @Test func rowsOfSeveralLinesScrollByLine() {
        let host = TestHost(size: Size(columns: 6, rows: 3)) {
            List { Text("one two three"); Text("four"); Text("five six") }
        }
        #expect(host.screen == "one\ntwo\nthree")
        host.scroll(.down, at: .zero)
        #expect(host.screen == "four\nfive\nsix")
    }
}
