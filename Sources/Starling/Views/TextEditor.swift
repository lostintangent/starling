/// A field for writing, as a composer's: it edits text the app owns, through a binding, and wraps it to its width,
/// grows a line at a time, keeps the cursor in view, and places the terminal's real cursor while it has focus. It
/// edits as a terminal person expects, with ⌃A, ⌃E, ⌃W, ⌃U, Alt and the arrows by word, and Shift+Enter or Alt+Enter
/// for a new line. Enter, Tab, Esc and the keys at its edges go on to the app.
///
/// The cursor counts the characters before it. An app that reads or moves it binds it too. Otherwise the editor keeps
/// its own, which goes to the end when the text changes from outside, as when the app clears it.
public struct TextEditor: View, Primitive, InputHandler {
    var isHitTestable: Bool { true }
    let text: Binding<String>
    let cursor: Binding<Int>?
    let prompt: Text?
    /// Whether it takes new lines, which a one-line text field doesn't.
    var allowsNewlines = true

    public init(text: Binding<String>, cursor: Binding<Int>? = nil, prompt: Text? = nil) {
        self.text = text
        self.cursor = cursor
        self.prompt = prompt
    }

    // Reading the text while the node is evaluated tracks it, so typing redraws the editor and nothing else.
    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        let state = node.cache as? EditorState ?? EditorState()
        state.read(text.wrappedValue, cursor: cursor?.wrappedValue)
        state.prompt = prompt
        node.cache = state
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        guard let state = node.cache as? EditorState else { return .zero }
        let shown = state.text.isEmpty ? prompt?.string ?? "" : state.text
        let width = proposal.columns ?? max(1, shown.split(separator: "\n", omittingEmptySubsequences: false)
            .map { ColumnWidth.of($0) }.max() ?? 0) + 1
        // An empty editor is as tall as its prompt, which wraps as its text would, within the lines it may take.
        let lines = state.text.isEmpty ? max(1, state.promptLines(width: width).count) : state.layout(width: width).rows
        let rows = min(max(lines, node.inherited.minimumLines), node.inherited.lineLimit ?? .max)
        return Size(columns: width, rows: min(rows, proposal.rows ?? rows))
    }

    func draw(_ node: Node, in region: Region) {
        guard let state = node.cache as? EditorState, region.size.columns > 0 else { return }
        let layout = state.layout(width: region.size.columns), point = layout.point(of: state.cursor)
        // The editor scrolls only as far as keeps the cursor in view.
        if point.row < state.scroll { state.scroll = point.row }
        if point.row >= state.scroll + region.size.rows { state.scroll = point.row - region.size.rows + 1 }
        state.scroll = max(0, min(state.scroll, layout.rows - region.size.rows))
        if state.text.isEmpty, let prompt {
            for (row, line) in state.promptLines(width: region.size.columns).enumerated() where row < region.size.rows {
                var column = 0
                for piece in line.pieces {
                    column = region.draw(piece.text, at: Point(column: column, row: row),
                                         style: prompt.runs[piece.run].emphasis.applied(to: region.style))
                }
            }
        } else {
            for row in state.scroll..<min(layout.lines.count, state.scroll + region.size.rows) {
                region.draw(layout.lines[row].text, at: Point(column: 0, row: row - state.scroll))
            }
        }
        let cursor = Point(column: point.column, row: point.row - state.scroll)
        if node.inherited.hasFocus { region.showCursor(at: cursor) } else { region.hideCursor() }
    }

    func drawsDifferently(from old: any View) -> Bool { true }

    func mount(_ node: Node, in tree: ViewTree) { tree.controls.insert(node.id) }
    func unmount(_ node: Node, from tree: ViewTree) { tree.controls.remove(node.id) }

    /// A click puts the cursor at the cell clicked, at the end of the line when it's past it, or at the end of the text
    /// when it's below the last line.
    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard mouse.action == .press(.left), node.frame.size.columns > 0 else { return .ignored }
        return edit(node, tree: tree) { text in
            guard let state = node.cache as? EditorState else { return .ignored }
            let layout = state.layout(width: node.frame.size.columns)
            let row = mouse.position.row - node.frame.minRow + state.scroll
            text.cursor = row < layout.lines.count
                ? layout.offset(row: row, column: mouse.position.column - node.frame.minColumn) : text.count
            return .handled
        }
    }

    func handle(paste pasted: String, node: Node, tree: ViewTree) -> KeyPress.Result {
        // Pasted text keeps its lines and its tabs as spaces, and loses every other control.
        var clean = ""
        for character in pasted.replacing("\r\n", with: "\n") {
            switch character {
            case "\n", "\r": clean.append(allowsNewlines ? "\n" : " ")
            case "\t": clean.append("    ")
            default: if ColumnWidth.of(character) > 0 || character == " " { clean.append(character) }
            }
        }
        return edit(node, tree: tree) { text in
            text.insert(clean)
            return .handled
        }
    }

    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result {
        let modifiers = key.modifiers.subtracting(.shift)
        return edit(node, tree: tree) { text in
            let cursor = text.cursor
            // Moving by word or line reads the characters around the cursor, which nothing else needs.
            func characters() -> [Character] { Array(text.text) }
            switch (key.code, modifiers) {
            case (.character(let character), []):
                text.insert(String(character))
            case (.enter, _) where allowsNewlines && (key.modifiers.contains(.shift) || key.modifiers.contains(.alt)):
                text.insert("\n")
            case (.backspace, []):
                guard cursor > 0 else { return .handled }
                text.replace((cursor - 1)..<cursor, with: "")
            case (.backspace, .alt), (.backspace, .control), (.character("w"), .control):
                text.replace(Self.wordStart(before: cursor, in: characters())..<cursor, with: "")
            case (.delete, []), (.character("d"), .control):
                guard cursor < text.count else { return .handled }
                text.replace(cursor..<(cursor + 1), with: "")
            case (.character("d"), .alt), (.delete, .alt):
                text.replace(cursor..<Self.wordEnd(after: cursor, in: characters()), with: "")
                text.cursor = cursor
            case (.character("u"), .control):
                text.replace(Self.lineStart(of: cursor, in: characters())..<cursor, with: "")
            case (.left, []):
                text.cursor = max(0, cursor - 1)
            case (.right, []):
                text.cursor = min(text.count, cursor + 1)
            case (.left, .alt), (.left, .control), (.character("b"), .alt):
                text.cursor = Self.wordStart(before: cursor, in: characters())
            case (.right, .alt), (.right, .control), (.character("f"), .alt):
                text.cursor = Self.wordEnd(after: cursor, in: characters())
            case (.home, []), (.character("a"), .control):
                text.cursor = Self.lineStart(of: cursor, in: characters())
            case (.end, []), (.character("e"), .control):
                text.cursor = Self.lineEnd(of: cursor, in: characters())
            case (.up, []), (.down, []):
                guard let state = node.cache as? EditorState, node.frame.size.columns > 0 else { return .ignored }
                let layout = state.layout(width: node.frame.size.columns), point = layout.point(of: cursor)
                let row = point.row + (key.code == .up ? -1 : 1)
                // At the first or last line, the arrow goes on to the app.
                guard row >= 0, row < layout.lines.count else { return .ignored }
                text.cursor = layout.offset(row: row, column: point.column)
            default:
                return .ignored
            }
            return .handled
        }
    }

    /// Makes an edit to the text as it is now, and writes back what changed: the app's text and cursor, and the
    /// editor's own cursor where the app keeps none.
    private func edit(_ node: Node, tree: ViewTree, _ change: (inout EditedText) -> KeyPress.Result)
        -> KeyPress.Result {
        let state = node.cache as? EditorState ?? EditorState()
        node.cache = state
        state.read(text.wrappedValue, cursor: cursor?.wrappedValue)
        var edited = EditedText(text: state.text, count: state.count, cursor: state.cursor)
        let result = change(&edited)
        guard result == .handled else { return result }
        let changed = edited.text != state.text
        state.take(edited)
        if changed { text.wrappedValue = edited.text }
        if let cursor, cursor.wrappedValue != edited.cursor { cursor.wrappedValue = edited.cursor }
        tree.invalidate(node)
        return result
    }

    private static func lineStart(of cursor: Int, in characters: [Character]) -> Int {
        var index = cursor
        while index > 0, characters[index - 1] != "\n" { index -= 1 }
        return index
    }

    private static func lineEnd(of cursor: Int, in characters: [Character]) -> Int {
        var index = cursor
        while index < characters.count, characters[index] != "\n" { index += 1 }
        return index
    }

    private static func wordStart(before cursor: Int, in characters: [Character]) -> Int {
        var index = cursor
        while index > 0, characters[index - 1].isWhitespace { index -= 1 }
        while index > 0, !characters[index - 1].isWhitespace { index -= 1 }
        return index
    }

    private static func wordEnd(after cursor: Int, in characters: [Character]) -> Int {
        var index = cursor
        while index < characters.count, characters[index].isWhitespace { index += 1 }
        while index < characters.count, !characters[index].isWhitespace { index += 1 }
        return index
    }
}

/// What an editor holds between frames: the text it last read, its cursor and prompt, their lines at its width, and
/// how far it's scrolled.
@MainActor
final class EditorState {
    private(set) var text = ""
    /// How many characters the text has, counted once for each text, since counting walks all of it.
    private(set) var count = 0
    var cursor = 0
    var prompt: Text?

    /// Takes the app's text, and its cursor where it keeps one. The editor's own cursor goes to the end when the text
    /// changed from outside, and otherwise stays within it.
    func read(_ text: String, cursor bound: Int?) {
        if text != self.text {
            self.text = text
            count = text.count
            cursor = count
        }
        cursor = min(max(0, bound ?? cursor), count)
    }

    /// Takes an edit the editor made.
    func take(_ edited: EditedText) {
        (text, count, cursor) = (edited.text, edited.count, edited.cursor)
    }
    var scroll = 0
    private var cached: (width: Int, text: String, layout: EditorLayout)?
    private var cachedPrompt: (width: Int, prompt: Text, lines: [Text.Line])?

    /// The text's lines at `width`, which hold however the cursor moves.
    func layout(width: Int) -> EditorLayout {
        if let cached, cached.width == width, cached.text == text { return cached.layout }
        let layout = EditorLayout(text: text, width: width)
        cached = (width, text, layout)
        return layout
    }

    /// The prompt's lines, wrapped where the text would wrap at `width`.
    func promptLines(width: Int) -> [Text.Line] {
        guard let prompt else { return [] }
        if let cachedPrompt, cachedPrompt.width == width, cachedPrompt.prompt == prompt { return cachedPrompt.lines }
        let key = TextLayout.Key(width: max(1, width - 1), rows: nil, lineLimit: nil, truncationMode: .tail)
        let lines = Text.lines(of: prompt.runs, key: key)
        cachedPrompt = (width, prompt, lines)
        return lines
    }
}

/// Text being edited, with its cursor, which an edit changes as a value before the editor writes it back.
struct EditedText {
    private(set) var text: String
    /// How many characters the text has.
    private(set) var count: Int
    var cursor: Int

    /// Puts `string` at the cursor and moves the cursor past it.
    mutating func insert(_ string: String) {
        replace(cursor..<cursor, with: string)
    }

    /// Replaces the characters in `range` with `string`, and puts the cursor after it.
    mutating func replace(_ range: Range<Int>, with string: String) {
        let range = range.clamped(to: 0..<count)
        let start = text.index(text.startIndex, offsetBy: range.lowerBound)
        let end = text.index(start, offsetBy: range.count)
        text.replaceSubrange(start..<end, with: string)
        let inserted = string.count
        count += inserted - range.count
        cursor = range.lowerBound + inserted
    }
}

/// An editor's text in lines at a width, with every character kept.
struct EditorLayout {
    struct Line {
        var text: Substring
        /// The character offset where the line starts.
        var start: Int
    }

    var lines: [Line] = []
    let width: Int
    var rows: Int { max(1, lines.count) }

    init(text: String, width: Int) {
        self.width = width
        // Lines break where wrapping breaks them, and a line's breaking spaces stay at its end, so every character
        // has a cell, and the cursor at a line's end sits after its last.
        var offset = 0
        for hardLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let pieces = hardLine.wrapped(toWidth: max(1, width - 1))
            for (index, piece) in pieces.enumerated() {
                let end = index + 1 < pieces.count ? pieces[index + 1].startIndex : hardLine.endIndex
                let line = hardLine[piece.startIndex..<end]
                lines.append(Line(text: line, start: offset))
                offset += line.count
            }
            offset += 1
        }
        if lines.isEmpty { lines = [Line(text: "", start: 0)] }
    }

    /// Where the cursor after `cursor` characters falls: on the last line that starts at or before it.
    func point(of cursor: Int) -> Point {
        var low = 0, high = lines.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lines[middle].start <= cursor { low = middle } else { high = middle - 1 }
        }
        let before = lines[low].text.prefix(cursor - lines[low].start)
        return Point(column: min(ColumnWidth.of(before), max(0, width - 1)), row: low)
    }

    /// The character offset on `row` nearest `column`. Past a line that wraps, it's before the space it breaks at, so
    /// it stays on that line.
    func offset(row: Int, column: Int) -> Int {
        let line = lines[row]
        let wraps = row + 1 < lines.count && lines[row + 1].start == line.start + line.text.count
        let text = wraps && line.text.last?.isWhitespace == true ? line.text.dropLast() : line.text
        var width = 0, count = 0
        for character in text where character != "\n" {
            let next = width + ColumnWidth.of(character)
            if next > column { break }
            width = next
            count += 1
        }
        return line.start + count
    }
}
