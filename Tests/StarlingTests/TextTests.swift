import Testing
import Starling
import StarlingTesting

@MainActor
@Suite struct TextTests {
    @Test func wrapsToTheWidthItsOffered() {
        let host = TestHost(size: Size(columns: 10, rows: 3)) { Text("the quick brown fox jumps") }
        #expect(host.screen == "the quick\nbrown fox\njumps")
    }

    @Test(arguments: [
        (Text.TruncationMode.tail, "Launch th…"), (.middle, "Launc…site"), (.head, "…ount site"),
    ])
    func truncatesOneLineWhereItsModeSays(mode: Text.TruncationMode, expected: String) {
        let host = TestHost(size: Size(columns: 10, rows: 1)) {
            Text("Launch the count site").lineLimit(1).truncationMode(mode)
        }
        #expect(host.screen == expected)
    }

    @Test func aLineLimitEndsTheLastLineWithAnEllipsis() {
        let host = TestHost(size: Size(columns: 10, rows: 4)) { Text("the quick brown fox jumps").lineLimit(2) }
        #expect(host.screen == "the quick\nbrown fox…")
    }

    @Test func interpolatedTextKeepsEachPiecesStyle() {
        let host = TestHost(size: Size(columns: 20, rows: 1)) {
            Text("\(Text("Lead").bold()) → \(Text("Designer").dim())").foregroundStyle(.palette(3))
        }
        #expect(host.screen == "Lead → Designer")
        let lead = host.terminal.style(at: Point(column: 0, row: 0))
        let arrow = host.terminal.style(at: Point(column: 5, row: 0))
        let designer = host.terminal.style(at: Point(column: 7, row: 0))
        #expect(lead.attributes == .bold && lead.foreground == .palette(3))
        #expect(arrow.attributes == [] && arrow.foreground == .palette(3))
        #expect(designer.attributes == .dim)
    }

    @Test func wideCharactersTakeTwoCells() {
        let host = TestHost(size: Size(columns: 8, rows: 2)) { Text("日本語の文") }
        #expect(host.screen == "日本語の\n文")
    }
}
