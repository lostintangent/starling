import Testing
import Starling
import StarlingTesting

@MainActor
@Suite struct MarkdownTests {
    private let style = MarkdownStyle(secondary: .rgb(140, 140, 150), rule: .rgb(70, 70, 80), raise: .rgb(40, 40, 46),
                                      string: .rgb(52, 211, 153))

    @Test func blocksSitALineApartAndListsSitTogether() {
        let host = TestHost(size: Size(columns: 24, rows: 12)) {
            Markdown([
                .heading(level: 1, Text("Plan")),
                .paragraph(Text("Ship the \(Text("list").bold()) first.")),
                .listItem(marker: "-", Text("one"), depth: 0),
                .listItem(marker: "-", Text("two"), depth: 1),
                .listItem(marker: "3.", Text("three"), depth: 0),
                .rule,
            ], style: style)
        }
        #expect(host.screen == """
            Plan

            Ship the list first.

            • one
              • two
            3. three

            ────────────────────────
            """)
        #expect(host.terminal.style(at: Point(column: 0, row: 0)).attributes == [.bold, .underline])
        #expect(host.terminal.style(at: Point(column: 0, row: 4)).foreground == style.secondary)
    }

    @Test func quotesHaveABarAndCodeIsRaisedAndHighlighted() {
        let host = TestHost(size: Size(columns: 30, rows: 8)) {
            Markdown([
                .quote(Text("a quote that wraps across lines")),
                .code(language: "swift", "let name = \"toy\" // hi"),
            ], style: style)
        }
        #expect(host.screen == """
            ▎ a quote that wraps across
            ▎ lines

             swift
             let name = "toy" // hi
            """)
        #expect(host.terminal.style(at: Point(column: 2, row: 0)).attributes == .italic)
        #expect(host.terminal.style(at: Point(column: 1, row: 4)).attributes == .bold)
        #expect(host.terminal.style(at: Point(column: 12, row: 4)).foreground == style.string)
        #expect(host.terminal.style(at: Point(column: 19, row: 4)).foreground == style.secondary)
        #expect(host.terminal.style(at: Point(column: 28, row: 4)).background == style.raise)
    }

    @Test func tablesDrawInLightLines() {
        let host = TestHost(size: Size(columns: 30, rows: 8)) {
            Markdown([.table([[Text("Task"), Text("Owner")], [Text("Wire the form"), Text("Ada")]])], style: style)
        }
        #expect(host.screen == """
            ┌───────────────┬───────┐
            │ Task          │ Owner │
            ├───────────────┼───────┤
            │ Wire the form │ Ada   │
            └───────────────┴───────┘
            """)
    }
}
