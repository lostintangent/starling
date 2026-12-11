import Observation
import Testing
import Starling
import StarlingTesting

private enum Field: Hashable { case composer, list, form }

@MainActor
@Observable
private final class Screen {
    let focus = Focus(Field.composer)
    var draft = ""
    var selection: TextSelection?
    /// Where the composer's cursor is: where the selection ends, or the end of the draft before it has one.
    var cursor: Int {
        get { selection?.range.upperBound ?? draft.count }
        set { selection = TextSelection(insertionPoint: newValue) }
    }
    var filter = ""
    var sent: [String] = []
    var taps = 0
    var completing = false
    var isDrawerOpen = false
    var isPanelOpen = false
    var panelIsAForm = false
    var openChip: String?
    var isPeekOpen = false
}

private enum Peek: Hashable { case rows, panel }

/// A heading's ink that a line style reads, as a theme's colors are.
@MainActor
@Observable
private final class StyleTheme {
    var heading = Color.rgb(255, 0, 0)
}

/// A field as a composer's: lines that grow, as part of what's around them.
@MainActor
private func field(_ text: Binding<String>, selection: Binding<TextSelection?>? = nil, prompt: Text? = nil) -> some View {
    TextField("", text: text, selection: selection, prompt: prompt, axis: .vertical).textFieldStyle(.plain)
}

/// What rows' menus chose, and which row's menu is open, for the menus the app opens too.
@MainActor
@Observable
private final class Menus {
    var chosen: [String] = []
    var open: String?
    var taps = 0
    /// Whether the menu was still open while its item's action ran.
    var wasOpenWhileChoosing = false
}

/// Rows whose popovers open on hover, one at a time, since their bindings share what's open.
@MainActor
@Observable
private final class Peeking {
    let focus = Focus(Peek.rows)
    var open: String?
}

private struct PeekingRows: View {
    let peeking: Peeking

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(["Ada", "Bo", "Cy"], id: \.self) { name in
                // The row's tap is what lights, inside the popover.
                Text(name).onTapGesture {}
                    .popover(isPresented: Binding(get: { peeking.open == name }, set: { peeking.open = $0 ? name : nil }),
                             arrowEdge: .trailing, presentsOnHover: true) {
                        Text(" about \(name)").focused(peeking.focus, equals: .panel)
                    }
            }
        }
        .hoverHighlight(0.1)
    }
}

@MainActor
@Suite struct InputTests {
    private func composer(_ screen: Screen, size: Size = Size(columns: 12, rows: 4),
                          reduceMotion: Bool = false, rendersBytes: Bool = false) -> TestHost {
        TestHost(size: size, reduceMotion: reduceMotion, rendersBytes: rendersBytes) {
            VStack(alignment: .leading) {
                Text("list").onTapGesture { screen.taps += 1 }.focused(screen.focus, equals: .list)
                field(Bindable(screen).draft, selection: Bindable(screen).selection, prompt: Text("Message"))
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
                field(Bindable(screen).draft).lineLimit(2...3).focused(screen.focus, equals: .composer)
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
                field(Bindable(screen).draft, prompt: Text("Reply to \(Text("Lead").bold()) or mention"))
                Text("bottom")
            }
        }
        #expect(host.screen == "Reply to\nLead or\nmention\nbottom")
        #expect(host.terminal.style(at: Point(column: 0, row: 1)).attributes.contains(.bold))
    }

    @Test func theCursorIsABlinkingBarThatHoldsStillUnderReducedMotion() {
        let host = composer(Screen(), rendersBytes: true)
        #expect(host.screen.contains("Message"))
        #expect(host.terminal.cursorShape == .bar && host.terminal.cursorBlinks)
        let reduced = composer(Screen(), reduceMotion: true, rendersBytes: true)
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
                if screen.completing { field(Bindable(screen).filter).focused(screen.focus, equals: .composer) }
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
                field(Bindable(screen).draft, prompt: Text("Message")).focused(screen.focus, equals: .composer)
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

    @Test func commandMovesAlongTheLineAsItShowsAndAcrossTheDraftAndShiftSelects() {
        let screen = Screen()
        let host = composer(screen)
        host.type("the quick brown fox")
        #expect(host.screen == "list\nthe quick\nbrown fox")
        // ⌘ and Home and End take the line as it wraps, and ⌃A and ⌃E the text up to a line break.
        host.press(Key(.left, .super))
        #expect(screen.cursor == 10)
        host.press(Key(.up))
        host.press(Key(.end))
        #expect(screen.cursor == 9)
        host.press(Key(.home))
        #expect(screen.cursor == 0)
        host.press(Key(.right, .super))
        #expect(screen.cursor == 9)
        host.press(Key("e", .control))
        #expect(screen.cursor == 19)
        host.press(Key(.up, .super))
        #expect(screen.cursor == 0)
        host.press(Key(.end, .control))
        #expect(screen.cursor == 19)
        // Shift selects as it moves, in inverse, and what's typed takes the selection's place.
        host.press(Key(.left, [.super, .shift]))
        #expect(host.terminal.style(at: Point(column: 0, row: 2)).attributes.contains(.inverse))
        #expect(!host.terminal.style(at: Point(column: 0, row: 1)).attributes.contains(.inverse))
        host.type("cat")
        #expect(screen.draft == "the quick cat")
        // A plain arrow ends a selection at its own edge.
        host.press(Key(.left, [.alt, .shift]))
        host.press(Key(.left, .shift))
        host.press(Key(.right))
        #expect(screen.cursor == 13)
        host.press(Key(.left, [.alt, .shift]))
        host.press(Key(.left))
        #expect(screen.cursor == 10)
        // Past the first line, Shift with ↑ takes the rest of the text, and a delete takes the selection.
        host.press(Key(.up, .shift))
        host.press(Key(.up, .shift))
        host.press(Key(.delete))
        #expect(screen.draft == "cat" && screen.cursor == 0)
        host.press(Key(.end, [.control, .shift]))
        host.press(Key(.backspace))
        #expect(screen.draft.isEmpty)
    }

    @Test(arguments: [ColorDepth.truecolor, .ansi])
    func aSelectionTakesItsFillHidesTheCursorAndCopiesOrCuts(depth: ColorDepth) {
        let screen = Screen()
        let fill = Color.rgb(50, 54, 62)
        let host = TestHost(size: Size(columns: 20, rows: 2), capabilities: Capabilities(colorDepth: depth)) {
            field(Bindable(screen).draft, selection: Bindable(screen).selection)
                .textSelectionColor(fill)
                .focused(screen.focus, equals: .composer)
        }
        host.type("ship it now")
        #expect(host.terminal.isCursorVisible)
        // Nothing's selected, so ⌘C goes on to the app.
        #expect(!host.press(Key("c", .super)))
        host.press(Key(.left, [.alt, .shift]))
        // The fill shows under the selection's own ink where the terminal shows it, and inverse where it doesn't.
        let style = host.terminal.style(at: Point(column: 8, row: 0))
        #expect(depth == .truecolor ? style.background == fill && !style.attributes.contains(.inverse)
                                    : style.attributes.contains(.inverse))
        #expect(!host.terminal.isCursorVisible)
        host.press(Key("c", .super))
        #expect(host.copied == ["now"] && screen.draft == "ship it now")
        host.press(Key("x", .super))
        #expect(host.copied == ["now", "now"] && screen.draft == "ship it ")
        #expect(host.terminal.isCursorVisible)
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

    @Test func aDocumentFillsItsFrameTakesEnterAsANewLineAndStopsItsArrowsAtItsEnds() {
        let screen = Screen()
        screen.draft = "one two"
        let host = TestHost(size: Size(columns: 20, rows: 6)) {
            VStack(alignment: .leading, spacing: 0) {
                TextEditor(text: Bindable(screen).draft, selection: Bindable(screen).selection)
                    .focused(screen.focus, equals: .composer)
                Text("status")
            }
            .onKeyPress(.enter) {
                screen.sent.append(screen.draft)
                return .handled
            }
        }
        // It takes the rows its stack leaves, so a click under the text lands at its end.
        #expect(host.point(of: "status") == Point(column: 0, row: 5))
        screen.focus.current = .list
        host.click(at: Point(column: 3, row: 3))
        #expect(screen.focus.current == .composer && screen.cursor == 7)
        // Enter adds a line in place of what's selected, and the app's handler outside the editor never sees it.
        screen.selection = TextSelection(range: 4..<7)
        host.update()
        #expect(host.terminal.style(at: Point(column: 4, row: 0)).attributes.contains(.inverse))
        #expect(!host.terminal.isCursorVisible)
        host.press(Key(.enter))
        #expect(screen.draft == "one \n" && screen.selection == TextSelection(insertionPoint: 5) && screen.sent.isEmpty)
        // ↑ on the first line goes to the start, and ↓ on the last to the end, selecting with Shift.
        host.press(Key(.up))
        host.press(Key(.up))
        #expect(screen.selection == TextSelection(insertionPoint: 0))
        host.press(Key(.down, .shift))
        host.press(Key(.down, .shift))
        #expect(screen.selection == TextSelection(range: 0..<5))
    }

    @Test func theWheelScrollsADocumentAndTheNextEditBringsBackTheCursor() {
        let screen = Screen()
        screen.draft = (1...10).map(String.init).joined(separator: "\n")
        let host = TestHost(size: Size(columns: 10, rows: 3)) {
            TextEditor(text: Bindable(screen).draft).focused(screen.focus, equals: .composer)
        }
        #expect(host.screen == "8\n9\n10" && host.terminal.isCursorVisible)
        // Three lines a notch, and no further than the first line.
        host.scroll(.up, at: Point(column: 0, row: 0))
        #expect(host.screen == "5\n6\n7" && !host.terminal.isCursorVisible)
        host.scroll(.up, at: Point(column: 0, row: 0))
        host.scroll(.up, at: Point(column: 0, row: 0))
        #expect(host.screen == "1\n2\n3")
        host.type("!")
        #expect(host.screen == "8\n9\n10!" && host.terminal.isCursorVisible)
    }

    @Test func aDocumentStylesOnlyTheLinesOnScreenByTheirNumberAndAgainForANewStyle() {
        let screen = Screen(), theme = StyleTheme()
        // A long document of lines that read alike, where those after a fence's opening are code.
        screen.draft = (0..<4000).map { $0 == 2 ? "```" : "# same" }.joined(separator: "\n")
        screen.selection = TextSelection(insertionPoint: 0)
        var styled: [Int] = []
        let host = TestHost(size: Size(columns: 12, rows: 4)) {
            let heading = theme.heading
            TextEditor(text: Bindable(screen).draft, selection: Bindable(screen).selection)
                .lineStyle { line, number in
                    styled.append(number)
                    return number > 2 ? Text(line).foregroundStyle(.rgb(0, 0, 255)) : Text(line).foregroundStyle(heading)
                }
                .focused(screen.focus, equals: .composer)
        }
        // Lines alike in text take their own style by number, and only the lines on screen are styled.
        _ = host.screen
        #expect(Set(styled) == [0, 1, 2, 3])
        #expect(host.terminal.style(at: Point(column: 2, row: 0)).foreground == .rgb(255, 0, 0))
        #expect(host.terminal.style(at: Point(column: 2, row: 3)).foreground == .rgb(0, 0, 255))
        styled = []
        host.type("x")
        #expect(Set(styled) == [0, 1, 2, 3] && host.screen.hasPrefix("x# same"))
        // A new style for unchanged text draws without typing, as after a change of theme.
        styled = []
        theme.heading = .rgb(0, 255, 0)
        host.update()
        #expect(!styled.isEmpty && host.terminal.style(at: Point(column: 2, row: 1)).foreground == .rgb(0, 255, 0))
        // What's selected shows above the styles, keeping their ink, and nothing else restyles a line.
        styled = []
        host.press(Key(.right, .shift))
        #expect(styled.isEmpty)
        let selected = host.terminal.style(at: Point(column: 1, row: 0))
        #expect(selected.foreground == .rgb(0, 255, 0) && selected.attributes.contains(.inverse))
    }

    @Test func aStyleThatDoesntSpellItsLineLeavesTheLinePlain() {
        let screen = Screen()
        screen.draft = "one\ntwo"
        let host = TestHost(size: Size(columns: 12, rows: 2)) {
            TextEditor(text: Bindable(screen).draft)
                .lineStyle { line, number in number == 0 ? Text("ONE").bold() : Text(line).bold() }
        }
        #expect(host.screen == "one\ntwo")
        #expect(!host.terminal.style(at: Point(column: 0, row: 0)).attributes.contains(.bold))
        #expect(host.terminal.style(at: Point(column: 0, row: 1)).attributes.contains(.bold))
    }

    @Test func aFieldSubmitsToTheNearestOnSubmitAndOneLineTakesNoNewLines() {
        let screen = Screen()
        var submitted: [String] = []
        let host = TestHost(size: Size(columns: 20, rows: 2)) {
            VStack(alignment: .leading, spacing: 0) {
                TextField("Name", text: Bindable(screen).draft)
                    .onSubmit { submitted.append("name") }
                    .focused(screen.focus, equals: .composer)
                TextField("Filter", text: Bindable(screen).filter).textFieldStyle(.plain)
            }
            .onSubmit { submitted.append("outer") }
            .onKeyPress(.enter) {
                screen.sent.append(screen.draft)
                return .handled
            }
        }
        // A field sits in a well, as its title prompts, unless it's plain.
        #expect(host.point(of: "Name") == Point(column: 1, row: 0) && host.point(of: "Filter") == Point(column: 0, row: 1))
        host.type("Ada")
        host.press(Key(.enter))
        #expect(submitted == ["name"] && screen.sent.isEmpty)
        // A line of text takes no new line, so Shift+Enter goes on to the app.
        host.press(Key(.enter, .shift))
        #expect(screen.draft == "Ada" && screen.sent.isEmpty)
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
        // A click on a view that isn't a control leaves the keyboard where it is.
        host.click(at: Point(column: 1, row: 0))
        #expect(screen.taps == 1 && screen.focus.current == .composer)
        screen.focus.current = .list
        host.update()
        #expect(!host.terminal.isCursorVisible)
        host.type("x")
        #expect(screen.draft.isEmpty)
    }

    @Test func aClickOnAnEditorGivesItTheKeyboardAndPutsTheCursorWhereItLanded() {
        let screen = Screen()
        let host = composer(screen)
        host.type("the quick brown fox")
        screen.focus.current = .list
        host.click(at: Point(column: 4, row: 1))
        #expect(screen.focus.current == .composer && screen.cursor == 4)
        // Past the end of a line that wraps, the cursor stays at that line's end.
        host.click(at: Point(column: 11, row: 1))
        #expect(screen.cursor == 9 && host.terminal.cursorPosition == Point(column: 9, row: 1))
        host.type("!")
        #expect(screen.draft == "the quick! brown fox")
    }

    @Test func aClickBelowAnEditorsLastLinePutsTheCursorAtTheEnd() {
        let screen = Screen()
        screen.draft = "one\ntwo"
        let host = TestHost(size: Size(columns: 12, rows: 4)) {
            field(Bindable(screen).draft, selection: Bindable(screen).selection).lineLimit(4...4)
        }
        host.click(at: Point(column: 8, row: 0))
        #expect(screen.cursor == 3)
        host.click(at: Point(column: 1, row: 3))
        #expect(screen.cursor == 7)
    }

    @Test func aClickOnAFieldGivesEveryFocusAroundItItsValue() {
        let screen = Screen()
        let row = Focus<String>()
        let host = TestHost(size: Size(columns: 12, rows: 1)) {
            field(Bindable(screen).draft).focused(row, equals: "name").focused(screen.focus, equals: .form)
        }
        host.click(at: Point(column: 0, row: 0))
        #expect(screen.focus.current == .form && row.current == "name")
    }

    @Test func aClickOnWhatADrawerDimsClosesItAndLandsInAnEditorThere() {
        let screen = Screen()
        screen.draft = "hello world"
        let host = TestHost(size: Size(columns: 12, rows: 2), reduceMotion: true) {
            VStack(alignment: .leading) {
                Text("transcript")
                field(Bindable(screen).draft, selection: Bindable(screen).selection)
                    .focused(screen.focus, equals: .composer)
            }
            .drawer(isPresented: Bindable(screen).isDrawerOpen, width: 4) {
                Text("list").focused(screen.focus, equals: .list)
            }
        }
        func open() {
            screen.isDrawerOpen = true
            screen.focus.current = .list
            host.update()
        }
        // Anywhere else the click only closes the drawer.
        open()
        host.click(at: Point(column: 8, row: 0))
        #expect(!screen.isDrawerOpen && screen.focus.current == .list)
        open()
        host.click(at: Point(column: 6, row: 1))
        #expect(!screen.isDrawerOpen && screen.focus.current == .composer && screen.cursor == 6)
    }

    @Test func aClickOnWhatsDimmedUnderAPanelGoesToTheDimAndToAnEditorThere() {
        let screen = Screen()
        screen.draft = "hello world"
        let close: @MainActor () -> Void = { screen.isPanelOpen = false }
        let host = TestHost(size: Size(columns: 12, rows: 2), reduceMotion: true) {
            VStack(alignment: .leading) {
                Text("transcript").onTapGesture { screen.taps += 1 }
                field(Bindable(screen).draft, selection: Bindable(screen).selection)
                    .focused(screen.focus, equals: .composer)
            }
            .dimmed(screen.isPanelOpen, onTap: screen.panelIsAForm ? nil : close)
        }
        func open() {
            screen.isPanelOpen = true
            screen.focus.current = .list
            host.update()
        }
        open()
        host.click(at: Point(column: 1, row: 0))
        #expect(!screen.isPanelOpen && screen.taps == 0 && screen.focus.current == .list)
        open()
        host.click(at: Point(column: 6, row: 1))
        #expect(!screen.isPanelOpen && screen.focus.current == .composer && screen.cursor == 6)
        // Under a form, a click does nothing at all.
        screen.panelIsAForm = true
        open()
        host.click(at: Point(column: 2, row: 1))
        #expect(screen.isPanelOpen && screen.focus.current == .list && screen.cursor == 6)
    }

    @Test func listRowsAndButtonsLightUnderThePointerOnlyWhenItCrossesOntoAnother() {
        var hovering: [Bool] = []
        let host = TestHost(size: Size(columns: 8, rows: 6), foreground: .rgb(200, 200, 200), background: .rgb(0, 0, 0),
                            rendersBytes: true) {
            VStack(alignment: .leading, spacing: 0) {
                List(["one", "two"], id: \.self) { Text($0) }.frame(height: 2)
                Button("tap") {}
                Text("plain")
                Text("picture").onTapGesture {}.hoverEffectDisabled()
                Text("follow").onHover { hovering.append($0) }
            }
            .hoverHighlight(0.5)
        }
        let lit = Color.rgb(100, 100, 100)
        func fill(_ row: Int, _ column: Int = 1) -> Color { host.terminal.style(at: Point(column: column, row: row)).background }
        // A list's row lights at its full width, and a button its own cells.
        host.move(to: Point(column: 1, row: 1))
        #expect(fill(1, 6) == lit && fill(0) == .default)
        // Moving within it draws nothing.
        let drawn = host.terminal.bytesRead
        host.move(to: Point(column: 2, row: 1))
        #expect(host.terminal.bytesRead == drawn)
        host.move(to: Point(column: 1, row: 2))
        #expect(fill(2) == lit && fill(1, 6) == .default)
        // What isn't tappable, or keeps from lighting, doesn't light.
        host.move(to: Point(column: 1, row: 3))
        host.move(to: Point(column: 1, row: 4))
        #expect(fill(3) == .default && fill(4) == .default)
        // A view that follows the pointer hears it come and go: as it moves off, at a key and as the window loses focus.
        host.move(to: Point(column: 1, row: 5))
        host.move(to: Point(column: 1, row: 3))
        host.move(to: Point(column: 1, row: 5))
        host.press(Key("x"))
        host.move(to: Point(column: 1, row: 5))
        host.setFocused(false)
        #expect(hovering == [true, false, true, false, true, false])
    }

    @Test func aDragHandleTakesItsHoveredInkUnderThePointer() {
        let rule = Color.rgb(90, 90, 90), accent = Color.rgb(250, 200, 40)
        let host = TestHost(size: Size(columns: 6, rows: 2)) {
            HStack(spacing: 0) {
                Text("list")
                Canvas { region in
                    for row in 0..<region.size.rows { _ = region.draw("│", at: Point(column: 0, row: row)) }
                }
                .foregroundStyle(rule, hovered: accent)
                .frame(width: 1)
                .gesture(DragGesture())
                Text("x")
            }
        }
        let edge = Point(column: 4, row: 1)
        #expect(host.terminal.style(at: edge).foreground == rule)
        host.move(to: edge)
        #expect(host.terminal.style(at: edge).foreground == accent)
        host.move(to: .zero)
        #expect(host.terminal.style(at: edge).foreground == rule)
    }

    @Test(arguments: [("ghostty 1.2.3", "ew-resize", ""), ("Thrush", "ew-resize", ""),
                      ("iTerm2 3.7.0", "sb_h_double_arrow", ""), ("Apple_Terminal 470", nil, nil)])
    func aPaneEdgeShowsAResizePointerWhereTheTerminalDrawsOne(name: String, shape: String?, reset: String?) {
        let host = TestHost(size: Size(columns: 6, rows: 2), capabilities: Capabilities(colorDepth: .truecolor, name: name)) {
            HStack(spacing: 0) {
                Text("list")
                Text("│\n│").pointerStyle(.columnResize)
                Text("x")
            }
        }
        host.move(to: Point(column: 4, row: 1))
        #expect(host.terminal.pointerShape == shape)
        host.move(to: .zero)
        #expect(host.terminal.pointerShape == reset)
    }

    @Test func insideTmuxThePointerKeepsItsShape() {
        let client = TmuxClient(terminal: "ghostty", passesThrough: true)
        let capabilities = Capabilities(colorDepth: .truecolor, name: "tmux 3.5").attached(to: client)
        let host = TestHost(size: Size(columns: 4, rows: 1), capabilities: capabilities) {
            Text("│").pointerStyle(.columnResize)
        }
        host.move(to: .zero)
        #expect(host.terminal.pointerShape == nil)
    }

    @Test func aPopoverOpensWhereThePointerRestsAndClosesOnceItsLeftForTheGrace() throws {
        let peeking = Peeking()
        let host = TestHost(size: Size(columns: 20, rows: 4)) { PeekingRows(peeking: peeking) }
        let away = Point(column: 10, row: 3)
        host.move(to: Point(column: 1, row: 0))
        host.advance(by: .milliseconds(499))
        #expect(peeking.open == nil)
        host.advance(by: .milliseconds(1))
        #expect(host.screen.hasPrefix("Ada about Ada"))
        // Crossing off the row and onto the panel within the grace keeps it.
        host.move(to: away)
        host.advance(by: .milliseconds(299))
        host.move(to: try #require(host.point(of: "about")))
        host.advance(by: .seconds(1))
        #expect(peeking.open == "Ada")
        // Resting on another row moves it there, once the grace has closed the first.
        host.move(to: Point(column: 0, row: 1))
        host.advance(by: .milliseconds(300))
        #expect(peeking.open == nil)
        host.advance(by: .milliseconds(200))
        #expect(peeking.open == "Bo")
        host.move(to: away)
        host.advance(by: .milliseconds(299))
        #expect(peeking.open == "Bo")
        host.advance(by: .milliseconds(1))
        #expect(peeking.open == nil && !host.screen.contains("about"))
    }

    @Test func thePointerClosesOnlyWhatItOpenedAndWhatClosesUnderItWaitsForItToComeBack() throws {
        let peeking = Peeking()
        let host = TestHost(size: Size(columns: 20, rows: 4)) { PeekingRows(peeking: peeking) }
        let away = Point(column: 10, row: 3), ada = Point(column: 1, row: 0), bo = Point(column: 1, row: 1)
        // What the app opens stays as the pointer comes and goes.
        peeking.open = "Ada"
        host.move(to: ada)
        host.move(to: away)
        host.advance(by: .seconds(1))
        #expect(peeking.open == "Ada")
        // What the pointer opened stays once a click lands in it, or once it has the keyboard.
        peeking.open = nil
        host.move(to: bo)
        host.advance(by: .milliseconds(500))
        host.click(at: try #require(host.point(of: "about Bo")))
        host.move(to: away)
        host.advance(by: .seconds(1))
        #expect(peeking.open == "Bo")
        peeking.open = nil
        host.move(to: Point(column: 1, row: 2))
        host.advance(by: .milliseconds(500))
        peeking.focus.current = .panel
        host.move(to: away)
        host.advance(by: .seconds(1))
        #expect(peeking.open == "Cy")
        // A key, or the window losing focus, isn't the pointer leaving.
        peeking.focus.current = .rows
        peeking.open = nil
        host.move(to: ada)
        host.advance(by: .milliseconds(500))
        host.press(Key("x"))
        host.setFocused(false)
        host.advance(by: .seconds(1))
        #expect(peeking.open == "Ada")
        host.setFocused(true)
        // Closed under the pointer, as Esc closes it, it opens again only once the pointer has left and come back.
        peeking.open = nil
        host.advance(by: .seconds(1))
        #expect(peeking.open == nil)
        host.move(to: away)
        host.move(to: ada)
        host.advance(by: .milliseconds(500))
        #expect(peeking.open == "Ada")
    }

    @Test func aClickThatClosesAPopoverOpenedOnHoverStillReachesWhatItLandsOn() {
        let peeking = Peeking()
        let menus = Menus()
        let host = TestHost(size: Size(columns: 30, rows: 6)) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(["Ada", "Bo"], id: \.self) { name in
                    Text(name).frame(width: 6, alignment: .leading)
                        .onTapGesture { menus.chosen.append(name) }
                        .contextMenu { Button("Edit") { menus.chosen.append("Edit \(name)") } }
                        .popover(isPresented: Binding(get: { peeking.open == name }, set: { peeking.open = $0 ? name : nil }),
                                 arrowEdge: .trailing, presentsOnHover: true) { Text("about \(name)") }
                }
                Text("plain").onTapGesture { menus.taps += 1 }
            }
        }
        // Shown by the app, as a member is while the keyboard rests on them, it closes as the click goes on to
        // another row, to its menu, or to anything else.
        peeking.open = "Ada"
        host.update()
        host.click(at: Point(column: 1, row: 1))
        #expect(peeking.open == nil && menus.chosen == ["Bo"])
        peeking.open = "Ada"
        host.update()
        host.click(at: Point(column: 1, row: 1), button: .right)
        #expect(peeking.open == nil && host.point(of: "Edit") != nil)
        host.press(Key(.escape))
        peeking.open = "Ada"
        host.update()
        host.click(at: Point(column: 1, row: 2))
        #expect(peeking.open == nil && menus.taps == 1)
    }

    @Test func whileAMenuIsOpenThePointerOpensNoPopoverAndWhatItOpenedCloses() async {
        let peeking = Peeking()
        let host = TestHost(size: Size(columns: 30, rows: 8)) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(["Ada", "Bo"], id: \.self) { name in
                    Text(name).frame(width: 6, alignment: .leading)
                        .contextMenu { Button("Edit") {} }
                        .popover(isPresented: Binding(get: { peeking.open == name }, set: { peeking.open = $0 ? name : nil }),
                                 arrowEdge: .trailing, presentsOnHover: true) { Text("about \(name)") }
                }
            }
        }
        host.move(to: Point(column: 1, row: 1))
        await host.wait(for: .milliseconds(500))
        #expect(peeking.open == "Bo")
        host.click(at: Point(column: 1, row: 1), button: .right)
        #expect(peeking.open == nil && host.point(of: "Edit") != nil)
        host.move(to: Point(column: 1, row: 0))
        await host.wait(for: .milliseconds(500))
        #expect(peeking.open == nil)
        // Once it closes, what the pointer rested on waits for it to leave and come back, and the rest open as before.
        host.press(Key(.escape))
        await host.wait(for: .milliseconds(500))
        #expect(peeking.open == nil)
        host.move(to: Point(column: 1, row: 1))
        await host.wait(for: .milliseconds(500))
        #expect(peeking.open == "Bo")
    }

    @Test func aQuietControlBrightensWhileLitAndTheWheelLightsWhatItBrings() {
        let host = TestHost(size: Size(columns: 12, rows: 2)) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Copy").foregroundStyle(.rgb(90, 90, 90), hovered: .rgb(220, 220, 220)).onTapGesture {}
                List(0..<20, id: \.self) { Text("row \($0)") }.frame(height: 1)
            }
            .hoverHighlight(0.1)
        }
        #expect(host.terminal.style(at: .zero).foreground == .rgb(90, 90, 90))
        host.move(to: .zero)
        #expect(host.terminal.style(at: .zero).foreground == .rgb(220, 220, 220))
        host.move(to: Point(column: 1, row: 1))
        let unlit = host.terminal.style(at: Point(column: 10, row: 0)).background
        #expect(host.screen.hasSuffix("row 0") && host.terminal.style(at: Point(column: 10, row: 1)).background != unlit)
        // The row the wheel scrolls under the pointer lights.
        host.scroll(.down, at: Point(column: 1, row: 1))
        host.advance(by: .seconds(1))
        #expect(!host.screen.hasSuffix("row 0") && host.terminal.style(at: Point(column: 10, row: 1)).background != unlit)
    }

    @Test func aClickOutsideABoundPopoverClosesItAndReachesOnlyAFieldOrAnotherChip() {
        let screen = Screen()
        screen.draft = "hello world"
        let host = TestHost(size: Size(columns: 20, rows: 6)) {
            VStack(alignment: .leading, spacing: 0) {
                // A row the pointer opens a popover on, whose click does something else.
                Text("transcript").onTapGesture { screen.taps += 1 }
                    .popover(isPresented: Bindable(screen).isPeekOpen, arrowEdge: .trailing, presentsOnHover: true) {
                        Text("peek")
                    }
                HStack(spacing: 1) {
                    ForEach(["A", "B"], id: \.self) { chip in
                        let isOpen = Binding(get: { screen.openChip == chip },
                                             set: { if !$0, screen.openChip == chip { screen.openChip = nil } })
                        let tap: @MainActor () -> Void = { screen.openChip = screen.openChip == chip ? nil : chip }
                        let list = Text("\(chip)'s list").onTapGesture { screen.taps += 10 }
                        // A's popover holds its tap, as a reaction chip's does, and B's tap holds its popover, over
                        // blank cells beside its text, as a row's does.
                        if chip == "A" {
                            Text(chip).onTapGesture(perform: tap).popover(isPresented: isOpen, arrowEdge: .bottom) { list }
                        } else {
                            Text(chip).frame(width: 3, alignment: .leading)
                                .popover(isPresented: isOpen, arrowEdge: .bottom) { list }
                                .onTapGesture(perform: tap)
                        }
                    }
                }
                Spacer().frame(height: 3)
                field(Bindable(screen).draft, selection: Bindable(screen).selection)
                    .focused(screen.focus, equals: .composer)
            }
        }
        screen.focus.current = .list
        host.click(at: Point(column: 0, row: 1))
        #expect(screen.openChip == "A" && host.screen.contains("A's list"))
        // The panel takes its own clicks, and the chip's own click closes it.
        host.click(at: Point(column: 1, row: 2))
        #expect(screen.taps == 10 && screen.openChip == "A")
        host.click(at: Point(column: 0, row: 1))
        #expect(screen.openChip == nil)
        // A click elsewhere only closes it, even on a row the pointer opens a popover on.
        host.click(at: Point(column: 0, row: 1))
        host.click(at: Point(column: 2, row: 0))
        #expect(screen.openChip == nil && screen.taps == 10)
        // A click on another chip switches to its list, whichever way round it holds its tap.
        host.click(at: Point(column: 0, row: 1))
        host.click(at: Point(column: 4, row: 1))
        #expect(screen.openChip == "B")
        host.click(at: Point(column: 0, row: 1))
        #expect(screen.openChip == "A")
        // A click on a field closes it and lands there.
        host.click(at: Point(column: 6, row: 5))
        #expect(screen.openChip == nil && screen.focus.current == .composer && screen.cursor == 6)
    }

    @Test func aRightClickOpensAMenuUnderThePointerThatKeysAClickOrAReleaseChooseFrom() {
        let menus = Menus()
        let host = TestHost(size: Size(columns: 30, rows: 10)) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(["alpha", "beta"], id: \.self) { row in
                    Text(row).frame(maxWidth: .infinity, alignment: .leading).contextMenu {
                        Button("Pin") { menus.chosen.append("Pin \(row)") }
                        Divider()
                        Button("Delete", role: .destructive) { menus.chosen.append("Delete \(row)") }
                    }
                }
                Text("plain").onTapGesture { menus.taps += 1 }
            }
            .menuColors(fill: .palette(0), selection: .palette(4), rule: .palette(8), destructive: .palette(1))
        }
        // Its top is on the row under the pointer and its left edge in the pointer's column, with nothing selected,
        // and items without keys leave out the keys' column. The click's own release, where it opened, chooses nothing.
        host.click(at: Point(column: 3, row: 0), button: .right)
        #expect(host.point(of: "╭") == Point(column: 3, row: 1))
        #expect(host.screen.contains("│  Pin     │") && host.screen.contains("│ ──────── │"))
        #expect(host.point(of: "▌") == nil && menus.chosen.isEmpty)
        #expect(host.terminal.style(at: host.point(of: "Delete")!).foreground == .palette(1))
        // ↑ from nothing selects the last, and the arrows pass over the divider.
        host.press(Key(.up))
        #expect(host.point(of: "▌ Delete") != nil)
        host.press(Key(.up))
        host.press(Key(.up))
        #expect(host.point(of: "▌ Pin") != nil)
        // The pointer moves the selection, and the divider takes neither the pointer nor a click.
        host.move(to: Point(column: 6, row: 4))
        #expect(host.point(of: "▌ Delete") != nil)
        host.move(to: Point(column: 6, row: 3))
        host.click(at: Point(column: 6, row: 3))
        #expect(host.point(of: "▌ Delete") != nil && menus.chosen.isEmpty)
        host.click(at: Point(column: 6, row: 2))
        #expect(menus.chosen == ["Pin alpha"] && host.point(of: "╭") == nil)
        // Pressing on a row, dragging onto an item and letting go chooses it in one go.
        host.drag(from: Point(column: 3, row: 1), to: Point(column: 6, row: 5), button: .right)
        #expect(menus.chosen == ["Pin alpha", "Delete beta"] && host.point(of: "╭") == nil)
        // The wheel waits while it's open, a click outside only closes it, and a right-click on another row opens
        // that row's.
        host.click(at: Point(column: 3, row: 0), button: .right)
        host.scroll(.down, at: Point(column: 0, row: 2))
        #expect(host.point(of: "╭") == Point(column: 3, row: 1))
        host.click(at: Point(column: 0, row: 2))
        #expect(host.point(of: "╭") == nil && menus.taps == 0)
        host.click(at: Point(column: 3, row: 0), button: .right)
        host.click(at: Point(column: 1, row: 1), button: .right)
        #expect(host.points(of: "╭") == [Point(column: 1, row: 2)])
        host.press(Key(.down))
        host.press(Key(.enter))
        #expect(menus.chosen.last == "Pin beta")
    }

    @Test func aClosedMenuMakesNoItems() {
        let menus = Menus()
        var made = 0
        let host = TestHost(size: Size(columns: 20, rows: 6)) {
            Text("alpha").contextMenu(isPresented: Binding(get: { menus.open != nil }, set: { menus.open = $0 ? "alpha" : nil })) {
                let _ = made += 1
                Button("Reply") {}
            }
        }
        host.update()
        #expect(made == 0)
        menus.open = "alpha"
        host.update()
        #expect(made > 0 && host.point(of: "Reply") != nil)
    }

    @Test func aMenuTheAppOpensHangsUnderItsRowOrOverItWhereThereIsNoRoomAndClosesBeforeItsItemRuns() {
        let menus = Menus()
        let host = TestHost(size: Size(columns: 30, rows: 10)) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(["alpha", "", "omega"], id: \.self) { row in
                    if row.isEmpty {
                        Spacer()
                    } else {
                        let isOpen = Binding(get: { menus.open == row }, set: { menus.open = $0 ? row : nil })
                        let choose = { (item: String) in
                            menus.chosen.append("\(item) \(row)")
                            menus.wasOpenWhileChoosing = menus.open != nil
                        }
                        Text(row).frame(maxWidth: .infinity, alignment: .leading)
                            .contextMenu(isPresented: isOpen, indent: 2) {
                                Button("Reply") { choose("Reply") }.keyboardShortcut("r")
                                Button("Copy") { choose("Copy") }.keyboardShortcut(.enter)
                            }
                            // A click on the row opens its menu, as one on an overview row does.
                            .onTapGesture { menus.open = row }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { Text("status") }
        }
        // Under its row, `indent` in, with the first item selected, and each item's key before its title.
        menus.open = "alpha"
        host.update()
        #expect(host.point(of: "╭") == Point(column: 2, row: 1))
        #expect(host.screen.contains("│▌ r  Reply  │") && host.screen.contains("│  ⏎  Copy   │"))
        // j moves, as no item takes it, and an item's key chooses it, closing the menu first.
        host.press(Key("j"))
        #expect(host.point(of: "▌ ⏎  Copy") != nil)
        host.press(Key("r"))
        #expect(menus.chosen == ["Reply alpha"] && !menus.wasOpenWhileChoosing && host.point(of: "╭") == nil)
        // Over its row where there's no room under it above the inset, and a click on another row, even one whose click
        // opens its menu, only closes it, as on the Mac.
        menus.open = "omega"
        host.update()
        #expect(host.point(of: "╰") == Point(column: 2, row: 7))
        host.click(at: Point(column: 0, row: 0))
        #expect(menus.open == nil)
        host.click(at: Point(column: 0, row: 0))
        #expect(menus.open == "alpha")
        // ⎋ closes it, and ⌃C closes it and goes on to the app.
        host.press(Key(.escape))
        #expect(menus.open == nil)
        menus.open = "alpha"
        host.update()
        #expect(!host.press(Key("c", .control)) && menus.open == nil)
        // A right-click sets the binding, and moves left only as far as it needs to.
        host.click(at: Point(column: 25, row: 8), button: .right)
        #expect(menus.open == "omega" && host.point(of: "╭") == Point(column: 16, row: 4) && host.point(of: "▌") == nil)
    }
}
