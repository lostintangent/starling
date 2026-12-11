import Observation
import Testing
import Starling
import StarlingTesting
@testable import StarlingSyntax

/// The tokens of a line as the text each covers and its kind.
private func read(_ line: String, _ language: Language, after state: LineState = .start) -> [String] {
    let line = line[...]
    return language.tokens(in: line, after: state).tokens.map { "\($0.kind):\(line[$0.range])" }
}

@MainActor
@Observable
private final class Notes {
    var text = ""
}

@MainActor
@Suite struct SyntaxTests {
    @Test func codeReadsKeywordsStringsAndCommentsAsItsLanguageWritesThem() {
        #expect(read(#"let name = "Ada \"A\"" // who"#, .swift)
            == ["keyword:let", #"string:"Ada \"A\"""#, "comment:// who"])
        #expect(read("SELECT name From people -- all", .sql) == ["keyword:SELECT", "keyword:From", "comment:-- all"])
        #expect(read(#"{"on": true, "off": null}"#, .json) == [#"string:"on""#, "keyword:true", #"string:"off""#, "keyword:null"])
        #expect(read("def f(x): # 'quoted'", .python) == ["keyword:def", "comment:# 'quoted'"])
        // Words run on through digits and past ASCII, so neither half of one is a keyword.
        #expect(read("if2 = ifé or1", .python).isEmpty)
        // A block comment carries on to the lines after it.
        let opened = Language.go.tokens(in: "x := 1 /* one", after: .start)
        #expect(read("two */ return", .go, after: opened.state) == ["comment:two */", "keyword:return"])
    }

    @Test func markdownReadsItsMarksAndSpansWithTheirDelimiters() {
        #expect(read("## Plans *now*", .markdown) == ["heading:## Plans *now*"])
        #expect(read("> - [x] **done** and *this* but not snake_case_name", .markdown)
            == ["quoteMarker:>", "listMarker:-", "taskMarker:[x]", "strong:**done**", "emphasis:*this*"])
        #expect(read("12. Read `code` at [the docs](https://x.y) and ![a](b.png), ~~not~~ __this__", .markdown)
            == ["listMarker:12.", "codeSpan:`code`", "linkLabel:[the docs]", "linkDestination:(https://x.y)",
                "linkLabel:![a]", "linkDestination:(b.png)", "strikethrough:~~not~~", "strong:__this__"])
        #expect(read("2 * 3 * 4, a_b_c and 1_000_000", .markdown).isEmpty)
    }

    @Test func aFenceReadsItsCodeAsItsTagSaysAndLeavesOthersAsTheyAre() {
        var state = LineState.start
        var lines: [[String]] = []
        for line in ["```swift", "let a = 1 /* open", "still */ var", "```", "```", "let b", "```", "~~~md", "**x**", "~~~"] {
            let read = Language.markdown.tokens(in: line[...], after: state)
            lines.append(read.tokens.map { "\($0.kind):\(line[$0.range])" })
            state = read.state
        }
        #expect(lines == [["fence:```swift"], ["keyword:let", "comment:/* open"], ["comment:still */", "keyword:var"],
                          ["fence:```"], ["fence:```"], [], ["fence:```"], ["fence:~~~md"], [], ["fence:~~~"]])
        // A line read alone carries on from the state of the line before it, as a hunk of a diff does.
        let inside = Language.markdown.tokens(in: "```js", after: .start).state
        #expect(read("const x = 'y'", .markdown, after: inside) == ["keyword:const", "string:'y'"])
    }

    @Test func aDocumentReadsAgainOnlyFromTheFirstLineThatChanged() {
        let lines = (0..<4000).map { $0 == 10 ? "```swift" : "let x = \($0)" }
        let document = SyntaxDocument(lines.joined(separator: "\n"), language: .markdown)
        #expect(document.tokens(line: 3000).map(\.kind) == [.keyword])
        #expect(document.state(before: 11).fence != nil)
        var changed = lines
        changed[2990] = "var y = 2"
        document.update(changed.joined(separator: "\n"))
        // Only the states from the line that changed are read again, and only as far as a line is asked for.
        #expect(document.ends.count == 2990)
        #expect(document.tokens(line: 2995).map(\.kind) == [.keyword] && document.ends.count == 2996)
        // Closing the fence above changes how the lines below read.
        changed[11] = "```"
        document.update(changed.joined(separator: "\n"))
        #expect(document.ends.count == 11 && document.tokens(line: 3000).isEmpty)
    }

    @Test func anEditorAndACodeBlockDrawInTheirKindsStyles() {
        let notes = Notes(), document = SyntaxDocument(language: .markdown)
        notes.text = "# Title\nsome **bold**"
        let styles = SyntaxStyles { kind, text in
            kind == .strong ? text.foregroundStyle(.rgb(255, 0, 0)) : SyntaxStyles.standard.styled(text, as: kind)
        }
        let host = TestHost(size: Size(columns: 24, rows: 4)) {
            VStack(alignment: .leading, spacing: 0) {
                TextEditor(text: Bindable(notes).text).syntaxHighlighting(document, styles: styles).frame(height: 2)
                Text(code: "SELECT a\nfrom t", language: .sql)
            }
        }
        #expect(host.screen == "# Title\nsome **bold**\nSELECT a\nfrom t")
        #expect(host.terminal.style(at: Point(column: 2, row: 0)).attributes.contains(.bold))
        #expect(host.terminal.style(at: Point(column: 7, row: 1)).foreground == .rgb(255, 0, 0))
        #expect(host.terminal.style(at: Point(column: 0, row: 2)).attributes.contains(.bold))
        #expect(host.terminal.style(at: Point(column: 0, row: 3)).attributes.contains(.bold))
        #expect(!host.terminal.style(at: Point(column: 7, row: 2)).attributes.contains(.bold))
    }
}
