import Observation
import Testing
import Starling
import StarlingTesting

private enum Field: Hashable { case composer, list }

@MainActor
@Observable
private final class Screen {
    let focus = Focus(Field.composer)
    let draft = EditableText()
    var sent: [String] = []
    var taps = 0
    var completing = false
}

@MainActor
@Suite struct InputTests {
    private func composer(_ screen: Screen, size: Size = Size(columns: 12, rows: 4)) -> TestHost {
        TestHost(size: size) {
            VStack(alignment: .leading) {
                Text("list").onTapGesture { screen.taps += 1 }.focused(screen.focus, equals: .list)
                TextEditor(screen.draft, prompt: Text("Message"))
                    .onKeyPress(.up) { screen.completing ? .handled : .ignored }
                    .focused(screen.focus, equals: .composer)
            }
            .onKeyPress(.enter) {
                screen.sent.append(screen.draft.text)
                screen.draft.text = ""
                return .handled
            }
        }
    }

    @Test func typingEditsTheFocusedEditorAndEnterGoesToTheApp() {
        let screen = Screen()
        let host = composer(screen)
        #expect(host.screen == "list\nMessage")
        host.type("hi there")
        #expect(host.screen == "list\nhi there")
        #expect(host.terminal.cursorPosition == Point(column: 8, row: 1))
        #expect(host.terminal.isCursorVisible)
        host.press(Key(.enter))
        #expect(screen.sent == ["hi there"])
        #expect(host.screen == "list\nMessage")
    }

    @Test func editingKeysMoveByCharacterWordAndLine() {
        let screen = Screen()
        let host = composer(screen)
        host.type("one two three")
        host.press(Key("w", .control))
        #expect(screen.draft.text == "one two ")
        host.press(Key(.left, .alt))
        host.press(Key(.backspace))
        #expect(screen.draft.text == "onetwo ")
        host.press(Key("a", .control))
        host.type("> ")
        #expect(screen.draft.text == "> onetwo ")
        host.press(Key("e", .control))
        host.press(Key(.enter, .shift))
        host.type("x")
        #expect(screen.draft.text == ">\u{20}onetwo \nx")
        host.press(Key("u", .control))
        #expect(screen.draft.text == "> onetwo \n")
    }

    @Test func longTextWrapsAndTheArrowsMoveByLine() {
        let screen = Screen()
        let host = composer(screen)
        host.type("the quick brown fox")
        #expect(host.screen == "list\nthe quick\nbrown fox")
        host.press(Key(.up))
        #expect(screen.draft.cursor == 9)
        // At the first line the arrow goes on, here to a handler between the editor and its focus.
        screen.completing = true
        #expect(host.press(Key(.up)))
        screen.completing = false
        #expect(!host.press(Key(.up)))
    }

    @Test func pasteKeepsLinesAndDropsControls() {
        let screen = Screen()
        let host = composer(screen, size: Size(columns: 20, rows: 4))
        host.paste("a\u{1b}[31mb\r\nc\td")
        #expect(screen.draft.text == "a[31mb\nc    d")
    }

    @Test func focusMovesTheCursorAndClicksReachTheirViews() {
        let screen = Screen()
        let host = composer(screen)
        host.click(at: Point(column: 1, row: 0))
        #expect(screen.taps == 1)
        screen.focus.current = .list
        host.update()
        #expect(!host.terminal.isCursorVisible)
        host.type("x")
        #expect(screen.draft.text.isEmpty)
    }
}
