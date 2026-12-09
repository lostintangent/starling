import Observation

/// Text a person edits, and where the cursor is in it, counted in characters. A `TextEditor` edits it, and the app
/// reads and changes it, as a composer saves its draft or completes a mention.
@Observable
@MainActor
public final class EditableText {
    public var text: String {
        get { storedText }
        set {
            storedText = newValue
            if storedCursor > newValue.count { storedCursor = newValue.count }
        }
    }

    /// How many characters are before the cursor, always within the text.
    public var cursor: Int {
        get { storedCursor }
        set { storedCursor = min(max(0, newValue), storedText.count) }
    }

    private var storedText: String
    private var storedCursor: Int

    public init(_ text: String = "") {
        storedText = text
        storedCursor = text.count
    }

    /// Puts `string` at the cursor and moves the cursor past it.
    public func insert(_ string: String) {
        let index = text.index(text.startIndex, offsetBy: cursor)
        text.insert(contentsOf: string, at: index)
        cursor += string.count
    }

    /// Replaces the characters in `range` with `string` in one edit, as completing a mention does, and puts the
    /// cursor after it.
    public func replace(_ range: Range<Int>, with string: String) {
        let range = range.clamped(to: 0..<storedText.count)
        let start = text.index(text.startIndex, offsetBy: range.lowerBound)
        let end = text.index(start, offsetBy: range.count)
        text.replaceSubrange(start..<end, with: string)
        cursor = range.lowerBound + string.count
    }
}

/// A field for writing, as a composer's: it wraps to its width, grows a line at a time, keeps the cursor in view,
/// and places the terminal's real cursor while it has focus. It edits as a terminal person expects, with ⌃A, ⌃E, ⌃W,
/// ⌃U, Alt and the arrows by word, and Shift+Enter or Alt+Enter for a new line. Enter, Tab, Esc and the keys at its
/// edges go on to the app.
public struct TextEditor: View, Primitive, InputHandler {
    var isHitTestable: Bool { true }
    public var body: Never { fatalError() }

    let text: EditableText
    let prompt: Text?

    public init(_ text: EditableText, prompt: Text? = nil) {
        self.text = text
        self.prompt = prompt
    }

    // Reading the text while the node is evaluated tracks it, so typing redraws the editor and nothing else.
    func children(of node: Node, into children: inout [ChildView]) {
        let state = node.cache as? EditorState ?? EditorState()
        state.text = text.text
        state.cursor = text.cursor
        state.prompt = prompt
        node.cache = state
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        guard let state = node.cache as? EditorState else { return .zero }
        let shown = state.text.isEmpty ? prompt?.string ?? "" : state.text
        let width = proposal.columns ?? max(1, shown.split(separator: "\n", omittingEmptySubsequences: false)
            .map { ColumnWidth.of($0) }.max() ?? 0) + 1
        // An empty editor is as tall as its prompt, which wraps as its text would.
        let rows = state.text.isEmpty ? max(1, state.promptLines(width: width).count) : state.layout(width: width).rows
        return Size(columns: width, rows: min(rows, proposal.rows ?? rows))
    }

    func draw(_ node: Node, in region: Region) {
        guard let state = node.cache as? EditorState, region.size.columns > 0 else { return }
        let layout = state.layout(width: region.size.columns)
        // The editor scrolls only as far as keeps the cursor in view.
        if layout.cursor.row < state.scroll { state.scroll = layout.cursor.row }
        if layout.cursor.row >= state.scroll + region.size.rows { state.scroll = layout.cursor.row - region.size.rows + 1 }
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
            for (row, line) in layout.lines.enumerated() where row >= state.scroll && row - state.scroll < region.size.rows {
                region.draw(line.text, at: Point(column: 0, row: row - state.scroll))
            }
        }
        let cursor = Point(column: layout.cursor.column, row: layout.cursor.row - state.scroll)
        if node.inherited.hasFocus { region.showCursor(at: cursor) } else { region.hideCursor() }
    }

    func drawsDifferently(from old: any View) -> Bool { true }

    func handle(paste pasted: String, node: Node, tree: ViewTree) -> KeyPress.Result {
        // Pasted text keeps its lines and its tabs as spaces, and loses every other control.
        var clean = ""
        for character in pasted.replacing("\r\n", with: "\n") {
            switch character {
            case "\n", "\r": clean.append("\n")
            case "\t": clean.append("    ")
            default: if ColumnWidth.of(character) > 0 || character == " " { clean.append(character) }
            }
        }
        text.insert(clean)
        return .handled
    }

    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result {
        let characters = Array(text.text)
        let cursor = text.cursor
        let modifiers = key.modifiers.subtracting(.shift)
        switch (key.code, modifiers) {
        case (.character(let character), []):
            text.insert(String(character))
        case (.enter, _) where key.modifiers.contains(.shift) || key.modifiers.contains(.alt):
            text.insert("\n")
        case (.backspace, []):
            guard cursor > 0 else { return .handled }
            text.replace((cursor - 1)..<cursor, with: "")
        case (.backspace, .alt), (.backspace, .control), (.character("w"), .control):
            text.replace(Self.wordStart(before: cursor, in: characters)..<cursor, with: "")
        case (.delete, []), (.character("d"), .control):
            guard cursor < characters.count else { return .handled }
            text.replace(cursor..<(cursor + 1), with: "")
        case (.character("d"), .alt), (.delete, .alt):
            text.replace(cursor..<Self.wordEnd(after: cursor, in: characters), with: "")
            text.cursor = cursor
        case (.character("u"), .control):
            text.replace(Self.lineStart(of: cursor, in: characters)..<cursor, with: "")
        case (.left, []):
            text.cursor = cursor - 1
        case (.right, []):
            text.cursor = cursor + 1
        case (.left, .alt), (.left, .control), (.character("b"), .alt):
            text.cursor = Self.wordStart(before: cursor, in: characters)
        case (.right, .alt), (.right, .control), (.character("f"), .alt):
            text.cursor = Self.wordEnd(after: cursor, in: characters)
        case (.home, []), (.character("a"), .control):
            text.cursor = Self.lineStart(of: cursor, in: characters)
        case (.end, []), (.character("e"), .control):
            text.cursor = Self.lineEnd(of: cursor, in: characters)
        case (.up, []), (.down, []):
            guard let state = node.cache as? EditorState, node.frame.size.columns > 0 else { return .ignored }
            let layout = state.layout(width: node.frame.size.columns)
            let row = layout.cursor.row + (key.code == .up ? -1 : 1)
            // At the first or last line, the arrow goes on to the app.
            guard row >= 0, row < layout.lines.count else { return .ignored }
            text.cursor = layout.offset(row: row, column: layout.cursor.column)
        default:
            return .ignored
        }
        return .handled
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
    var text = ""
    var cursor = 0
    var prompt: Text?
    var scroll = 0
    private var cached: (width: Int, text: String, cursor: Int, layout: EditorLayout)?
    private var cachedPrompt: (width: Int, prompt: Text, lines: [Text.Line])?

    func layout(width: Int) -> EditorLayout {
        if let cached, cached.width == width, cached.text == text, cached.cursor == cursor { return cached.layout }
        let layout = EditorLayout(text: text, cursor: cursor, width: width)
        cached = (width, text, cursor, layout)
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

/// An editor's text in lines at a width, with every character kept, and where its cursor falls.
struct EditorLayout {
    struct Line {
        var text: Substring
        /// The character offset where the line starts.
        var start: Int
    }

    var lines: [Line] = []
    var cursor = Point.zero
    var rows: Int { max(1, lines.count) }

    init(text: String, cursor: Int, width: Int) {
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
        var row = lines.count - 1
        while row > 0, lines[row].start > cursor { row -= 1 }
        let before = lines[row].text.prefix(cursor - lines[row].start)
        self.cursor = Point(column: min(ColumnWidth.of(before), max(0, width - 1)), row: row)
    }

    /// The character offset on `row` nearest `column`.
    func offset(row: Int, column: Int) -> Int {
        let line = lines[row]
        var width = 0, count = 0
        for character in line.text where character != "\n" {
            let next = width + ColumnWidth.of(character)
            if next > column { break }
            width = next
            count += 1
        }
        return line.start + count
    }
}
