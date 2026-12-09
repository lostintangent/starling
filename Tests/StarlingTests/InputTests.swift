import Observation
import Testing
import Starling
import StarlingTesting

private enum Field: Hashable { case composer, list }

@MainActor
@Observable
private final class Screen {
    let focus = Focus(Field.composer)
    var draft = ""
    var cursor = 0
    var filter = ""
    var sent: [String] = []
    var taps = 0
    var completing = false
}

@MainActor
@Suite struct InputTests {
    private func composer(_ screen: Screen, size: Size = Size(columns: 12, rows: 4),
                          reduceMotion: Bool = false) -> TestHost {
        TestHost(size: size, reduceMotion: reduceMotion) {
            VStack(alignment: .leading) {
                Text("list").onTapGesture { screen.taps += 1 }.focused(screen.focus, equals: .list)
                TextEditor(text: Bindable(screen).draft, cursor: Bindable(screen).cursor, prompt: Text("Message"))
                    .onKeyPress(.up) { screen.completing ? .handled : .ignored }
                    .onPaste { $0.hasPrefix("/") ? .handled : .ignored }
                    .focused(screen.focus, equals: .composer)
            }
            .onKeyPress(.enter) {
                screen.sent.append(screen.draft)
                screen.draft = ""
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

    @Test func withNothingFocusedAKeyReachesAHandlerInsideABackground() {
        let screen = Screen()
        let host = TestHost(size: Size(columns: 6, rows: 1)) {
            Text("list")
                .onKeyPress(Key("n")) {
                    screen.taps += 1
                    return .handled
                }
                .background { Text("······") }
        }
        #expect(host.press(Key("n")) && screen.taps == 1)
    }

    @Test func anEditorGrowsWithinItsLineLimitThenScrolls() {
        let screen = Screen()
        let host = TestHost(size: Size(columns: 10, rows: 6)) {
            VStack(alignment: .leading) {
                TextEditor(text: Bindable(screen).draft).lineLimit(2...3).focused(screen.focus, equals: .composer)
                Text("end")
            }
        }
        #expect(host.screen == "\n\nend")
        host.type("one two three four five six")
        #expect(host.screen == "three\nfour five\nsix\nend")
    }

    @Test func aLongPromptWrapsAsTextWould() {
        let screen = Screen()
        let host = TestHost(size: Size(columns: 12, rows: 4)) {
            VStack(alignment: .leading) {
                TextEditor(text: Bindable(screen).draft, prompt: Text("Reply to \(Text("Lead").bold()) or mention"))
                Text("bottom")
            }
        }
        #expect(host.screen == "Reply to\nLead or\nmention\nbottom")
        #expect(host.terminal.style(at: Point(column: 0, row: 1)).attributes.contains(.bold))
    }

    @Test func theCursorIsABlinkingBarThatHoldsStillUnderReducedMotion() {
        let host = composer(Screen())
        #expect(host.screen.contains("Message"))
        #expect(host.terminal.cursorShape == .bar && host.terminal.cursorBlinks)
        let reduced = composer(Screen(), reduceMotion: true)
        #expect(reduced.screen.contains("Message"))
        #expect(reduced.terminal.cursorShape == .bar && !reduced.terminal.cursorBlinks)
    }

    @Test func completingAMentionReplacesWhatWasTypedInOneEdit() {
        let screen = Screen()
        let host = composer(screen, size: Size(columns: 30, rows: 4))
        host.type("Looks great @i")
        #expect(screen.cursor == 14)
        (screen.draft, screen.cursor) = ("Looks great @iris ", 18)
        host.type("ship it")
        #expect(host.screen == "list\nLooks great @iris ship it")
    }

    @Test func keysReadTogetherAfterOneThatOpensAFieldGoToThatField() {
        let screen = Screen()
        let host = TestHost(size: Size(columns: 12, rows: 2)) {
            VStack(alignment: .leading) {
                Text("list")
                    .onKeyPress(Key("/")) {
                        screen.completing = true
                        screen.focus.current = .composer
                        return .handled
                    }
                    .focused(screen.focus, equals: .list)
                if screen.completing { TextEditor(text: Bindable(screen).filter).focused(screen.focus, equals: .composer) }
            }
        }
        screen.focus.current = .list
        #expect(host.screen == "list")
        // A quick typist's "/rel" arrives in one read.
        host.type("/rel")
        #expect(screen.filter == "rel" && host.screen == "list\nrel")
    }

    @Test func keysReadTogetherAfterOneThatMovesFocusToTheComposerGoToTheComposer() {
        let screen = Screen()
        let host = TestHost(size: Size(columns: 20, rows: 2)) {
            VStack(alignment: .leading) {
                Text("Ada's message")
                    .onKeyPress(Key("r")) {
                        screen.draft = "@ada "
                        screen.focus.current = .composer
                        return .handled
                    }
                    .focused(screen.focus, equals: .list)
                TextEditor(text: Bindable(screen).draft, prompt: Text("Message")).focused(screen.focus, equals: .composer)
            }
        }
        screen.focus.current = .list
        // Reply, then the words typed after it in the same read, then a paste. The editor keeps its own cursor,
        // which goes to the end of the text Reply set.
        host.type("rok")
        host.paste(" thanks")
        #expect(screen.draft == "@ada ok thanks")
    }

    @Test func editingKeysMoveByCharacterWordAndLine() {
        let screen = Screen()
        let host = composer(screen)
        host.type("one two three")
        host.press(Key("w", .control))
        #expect(screen.draft == "one two ")
        host.press(Key(.left, .alt))
        host.press(Key(.backspace))
        #expect(screen.draft == "onetwo ")
        host.press(Key("a", .control))
        host.type("> ")
        #expect(screen.draft == "> onetwo ")
        host.press(Key("e", .control))
        host.press(Key(.enter, .shift))
        host.type("x")
        #expect(screen.draft == ">\u{20}onetwo \nx")
        host.press(Key("u", .control))
        #expect(screen.draft == "> onetwo \n")
    }

    @Test func longTextWrapsAndTheArrowsMoveByLine() {
        let screen = Screen()
        let host = composer(screen)
        host.type("the quick brown fox")
        #expect(host.screen == "list\nthe quick\nbrown fox")
        host.press(Key(.up))
        #expect(screen.cursor == 9)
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
        #expect(screen.draft == "a[31mb\nc    d")
        // What a handler between the editor and its focus takes never reaches the editor.
        host.paste("/Users/ada/hero.png")
        #expect(screen.draft == "a[31mb\nc    d")
    }

    @Test func aDragKeepsTheMouseFromItsPressUntilTheButtonComesUp() {
        var moves: [Int] = [], ended: Int?
        let host = TestHost(size: Size(columns: 20, rows: 1)) {
            HStack(spacing: 0) {
                Text("│").gesture(DragGesture()
                    .onChanged { moves.append($0.translation.columns) }
                    .onEnded { ended = $0.translation.columns })
                Text("transcript")
            }
        }
        // The pointer leaves the edge for the transcript, and the edge still has it.
        host.drag(from: Point(column: 0, row: 0), to: Point(column: 8, row: 0))
        #expect(moves == [8] && ended == 8)
        host.drag(from: Point(column: 4, row: 0), to: Point(column: 1, row: 0))
        #expect(moves == [8])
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
        #expect(screen.draft.isEmpty)
    }
}
