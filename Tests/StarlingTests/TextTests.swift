import Testing
import Starling
import StarlingTesting

@MainActor
@Suite struct TextTests {
    @Test func aQueryRanksWholeTextsThenPrefixesThenContainingThenLettersInOrder() {
        let titles = ["Design the hero", "Other", "h-e-r-o tasks", "Hero directions", "hero", "Shared notes"]
        let ranked = titles.ranked(matching: "Hero") { $0 }
        #expect(ranked.map(\.element) == ["hero", "Hero directions", "Design the hero", "h-e-r-o tasks"])
        #expect(ranked.map(\.match.kind) == [.exact, .prefix, .contains, .letters])
        #expect(ranked[3].match.offsets == [0, 2, 4, 6])
        // Case, accents, width and punctuation don't count.
        #expect(TextMatch("studio-demo", in: "Studio demo")?.kind == .exact)
        #expect(TextMatch("cafe", in: "Café")?.kind == .exact)
        #expect(TextMatch("ＡＢ", in: "ab")?.kind == .exact)
        #expect(TextMatch("", in: "anything")?.kind == .exact)
    }

    @Test func theMatchedLettersDrawBold() {
        let match = TextMatch("dsh", in: "Design the hero")
        let host = TestHost(size: Size(columns: 20, rows: 1)) { Text("Design the hero", highlighting: match) }
        #expect(host.screen == "Design the hero")
        let bold = (0..<15).filter { host.terminal.style(at: Point(column: $0, row: 0)).attributes.contains(.bold) }
        #expect(bold == [0, 2, 8])
    }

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

    @Test func interpolatedTextKeepsEachPiecesStyleOverTheWholes() {
        let host = TestHost(size: Size(columns: 20, rows: 1)) {
            Text("\(Text("Lead").bold().foregroundStyle(.default)) → \(Text("Designer").dim().bold(false))")
                .foregroundStyle(.palette(3)).bold()
        }
        #expect(host.screen == "Lead → Designer")
        let lead = host.terminal.style(at: Point(column: 0, row: 0))
        let arrow = host.terminal.style(at: Point(column: 5, row: 0))
        let designer = host.terminal.style(at: Point(column: 7, row: 0))
        // A piece's own ink and weight hold, and the whole's fill in the rest, as in SwiftUI.
        #expect(lead.attributes == .bold && lead.foreground == .default)
        #expect(arrow.attributes == .bold && arrow.foreground == .palette(3))
        #expect(designer.attributes == .dim && designer.foreground == .palette(3))
    }

    @Test func wideCharactersTakeTwoCells() {
        let host = TestHost(size: Size(columns: 8, rows: 2)) { Text("日本語の文") }
        #expect(host.screen == "日本語の\n文")
    }

    @Test func aTableDrawsInLightLinesWithItsHeaderBold() {
        let host = TestHost(size: Size(columns: 30, rows: 8)) {
            Table([[Text("Task"), Text("Owner")], [Text("Wire the form"), Text("Ada")]], rule: .palette(8))
        }
        #expect(host.screen == """
            ┌───────────────┬───────┐
            │ Task          │ Owner │
            ├───────────────┼───────┤
            │ Wire the form │ Ada   │
            └───────────────┴───────┘
            """)
        #expect(host.terminal.style(at: Point(column: 2, row: 1)).attributes == .bold)
        #expect(host.terminal.style(at: Point(column: 0, row: 0)).foreground == .palette(8))
    }
}
