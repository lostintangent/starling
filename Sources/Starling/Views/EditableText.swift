/// The editing under `TextField` and `TextEditor`: it edits text the app owns, through a binding, wraps it to its
/// width, keeps the cursor in view, and places the terminal's real cursor while it has focus. It edits as a terminal
/// person expects, with ⌃A, ⌃E, ⌃W, ⌃U, Alt and the arrows by word, and as the Mac does, with ⌘← and ⌘→ or Home and
/// End along the line as it shows, ⌘↑ and ⌘↓ or ⌃Home and ⌃End across the whole text, and Shift with any of them
/// selecting, for what's typed or deleted next to replace, or ⌘C and ⌘X to copy or cut. A selection shows on
/// `.textSelectionColor`, or in inverse, and hides the cursor. A terminal sends ⌘ only where it keeps none of those keys
/// for itself. The wheel scrolls what doesn't fit, leaving the cursor where it is until the next edit or move brings
/// it back into view. Tab and Esc go on to the app.
///
/// Where the app binds the selection, it reads and places the cursor and what's selected. Otherwise the editor keeps
/// its own, and the cursor goes to the end when the text changes from outside, as when the app clears it.
struct EditableText: View, Primitive, InputHandler {
    /// What the text is: a field's, which Enter submits, or a document's, which Enter adds a line to.
    enum Role: Equatable {
        /// A field grows a line at a time within its `.lineLimit`. Enter runs the nearest `.onSubmit` or goes on to the
        /// app, and so do ↑ and ↓ at its first and last lines. With `newlines`, Shift+Enter and Alt+Enter add a line,
        /// and without, pasted lines join with spaces.
        case field(newlines: Bool)
        /// A document fills the room it's offered. Enter adds a line, and ↑ and ↓ at its first and last lines go to
        /// its start and end, as a Mac's text view does.
        case document
    }

    var isHitTestable: Bool { true }
    let text: Binding<String>
    let selection: Binding<TextSelection?>?
    let prompt: Text?
    let role: Role
    /// Styles each line between breaks as it shows, from its text and its number.
    var lineStyle: (@MainActor (Substring, Int) -> Text)?

    private var allowsNewlines: Bool { role != .field(newlines: false) }

    // Reading the text while the node is evaluated tracks it, so typing redraws the editor and nothing else.
    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        let state = node.cache as? EditorState ?? EditorState()
        state.read(text.wrappedValue, selection: selection?.wrappedValue)
        state.prompt = prompt
        // A selection takes the fill the app gives it where the terminal shows it, and is inverse elsewhere.
        let fill = node.inherited.textSelection
        state.selectionFill = fill != .default && tree.environment.capabilities.colorDepth > .ansi ? fill : nil
        node.cache = state
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        guard let state = node.cache as? EditorState else { return .zero }
        let shown = state.text.isEmpty ? prompt?.string ?? "" : state.text
        let width = proposal.columns ?? max(1, shown.split(separator: "\n", omittingEmptySubsequences: false)
            .map { ColumnWidth.of($0) }.max() ?? 0) + 1
        // An empty editor is as tall as its prompt, which wraps as its text would, within the lines it may take.
        let lines = state.text.isEmpty ? max(1, state.promptLines(width: width).count) : state.layout(width: width).rows
        if role == .document { return Size(columns: width, rows: proposal.rows ?? lines) }
        let rows = min(max(lines, node.inherited.minimumLines), node.inherited.lineLimit ?? .max)
        return Size(columns: width, rows: min(rows, proposal.rows ?? rows))
    }

    func draw(_ node: Node, in region: Region) {
        guard let state = node.cache as? EditorState, region.size.columns > 0 else { return }
        let layout = state.layout(width: region.size.columns), point = layout.point(of: state.cursor)
        // The editor scrolls only as far as keeps the cursor in view, unless the wheel has moved it since.
        if state.followsCursor {
            if point.row < state.scroll { state.scroll = point.row }
            if point.row >= state.scroll + region.size.rows { state.scroll = point.row - region.size.rows + 1 }
        }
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
            let selected = state.selection
            // The styles the app gives each line, kept while the editor's value and text are the ones they were for,
            // since a new value may style unchanged text differently, as after a change of theme.
            if lineStyle != nil, state.styled.version != node.version || state.styled.text != state.text {
                state.styled = (node.version, state.text, [:])
            }
            // Styling counts the lines between breaks, from the first on screen.
            var number = lineStyle == nil ? 0 : layout.lineNumber(of: state.scroll)
            for row in state.scroll..<min(layout.lines.count, state.scroll + region.size.rows) {
                let line = layout.lines[row], at = Point(column: 0, row: row - state.scroll)
                let end = line.start + line.text.count
                let hard = lineStyle == nil ? nil : layout.hardLine(of: row)
                let runs = lineStyle.flatMap { style in
                    hard.flatMap { styledRuns(of: $0.text, number: number, state: state, style: style) }
                }
                if lineStyle != nil, layout.endsLine(row) { number += 1 }
                // A plain line with nothing selected draws whole.
                guard runs != nil || selected?.overlaps(line.start..<(end + 1)) == true else {
                    region.draw(line.text, at: at)
                    continue
                }
                draw(line, at: at, runs: runs, hardStart: hard?.start ?? line.start, selected: selected, state: state,
                     in: region)
                // The selection takes a cell for a line break it holds.
                let breaks = row + 1 < layout.lines.count && layout.lines[row + 1].start == end + 1
                if breaks, let selected, selected.contains(end) {
                    region.draw(" ", at: Point(column: ColumnWidth.of(line.text), row: at.row),
                                style: selectionStyle(region.style, state: state))
                }
            }
        }
        let cursor = Point(column: point.column, row: point.row - state.scroll)
        // The cursor hides while there's a selection, as on the Mac, and while it's scrolled out of view.
        if node.inherited.hasFocus, state.selection == nil, (0..<region.size.rows).contains(cursor.row) {
            region.showCursor(at: cursor)
        } else {
            region.hideCursor()
        }
    }

    func drawsDifferently(from old: any View) -> Bool { true }

    /// The runs `style` gives the line between breaks numbered `number`, made once while they're kept, or nil where
    /// they don't spell the line, which then draws plain.
    private func styledRuns(of line: Substring, number: Int, state: EditorState,
                            style: @MainActor (Substring, Int) -> Text) -> [Text.Run]? {
        if let runs = state.styled.lines[number] { return runs }
        let text = style(line, number)
        let runs = text.string == line ? text.runs : nil
        state.styled.lines[number] = .some(runs)
        return runs
    }

    /// Draws a row of the text in pieces, each in its run's style over the editor's, and on the selection's fill
    /// where it's selected.
    private func draw(_ line: EditorLayout.Line, at point: Point, runs: [Text.Run]?, hardStart: Int,
                      selected: Range<Int>?, state: EditorState, in region: Region) {
        // Where each run starts and ends, from the start of the row's line between breaks.
        var bounds: [(range: Range<Int>, emphasis: Emphasis)] = []
        var start = hardStart
        for run in runs ?? [] {
            let count = run.string.count
            bounds.append((start..<start + count, run.emphasis))
            start += count
        }
        let end = line.start + line.text.count
        // The row splits where a run or the selection starts or ends.
        var cuts = Set([line.start, end])
        for bound in bounds { cuts.formUnion([bound.range.lowerBound, bound.range.upperBound]) }
        if let selected { cuts.formUnion([selected.lowerBound, selected.upperBound]) }
        let points = cuts.filter { (line.start...end).contains($0) }.sorted()
        var column = point.column, rest = line.text[...], run = 0
        for (from, to) in zip(points, points.dropFirst()) where to > from {
            let piece = rest.prefix(to - from)
            rest = rest.dropFirst(to - from)
            while run < bounds.count, bounds[run].range.upperBound <= from { run += 1 }
            var style = run < bounds.count && bounds[run].range.contains(from)
                ? bounds[run].emphasis.applied(to: region.style) : region.style
            if selected?.contains(from) == true { style = selectionStyle(style, state: state) }
            column = region.draw(piece, at: Point(column: column, row: point.row), style: style)
        }
    }

    /// `style` as it shows selected: on the selection's fill, keeping its ink, or in inverse where there's no fill.
    private func selectionStyle(_ style: Style, state: EditorState) -> Style {
        var style = style
        if let fill = state.selectionFill { style.background = fill } else { style.attributes.formSymmetricDifference(.inverse) }
        return style
    }

    func mount(_ node: Node, in tree: ViewTree) { tree.controls.insert(node.id) }
    func unmount(_ node: Node, from tree: ViewTree) { tree.controls.remove(node.id) }

    /// A click puts the cursor at the cell clicked, at the end of the line when it's past it, or at the end of the text
    /// when it's below the last line. The wheel scrolls what doesn't fit, three lines a notch, as a list does, and at
    /// the end it can go, goes on to the views around it.
    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        if case .scroll(let direction) = mouse.action, direction == .up || direction == .down {
            guard let state = node.cache as? EditorState, node.frame.size.columns > 0 else { return .ignored }
            let most = max(0, state.layout(width: node.frame.size.columns).rows - node.frame.size.rows)
            let scroll = max(0, min(state.scroll + (direction == .up ? -3 : 3), most))
            guard scroll != state.scroll else { return .ignored }
            state.scroll = scroll
            state.followsCursor = false
            tree.invalidate(node)
            return .handled
        }
        guard mouse.action == .press(.left), node.frame.size.columns > 0 else { return .ignored }
        return edit(node, tree: tree) { text in
            guard let state = node.cache as? EditorState else { return .ignored }
            let layout = state.layout(width: node.frame.size.columns)
            let row = mouse.position.row - node.frame.minRow + state.scroll
            text.move(to: row < layout.lines.count
                ? layout.offset(row: row, column: mouse.position.column - node.frame.minColumn) : text.count,
                      extends: false)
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
        // Enter submits a field, through the nearest `.onSubmit` around it, or else goes on to the app.
        if case .field = role, key == Key(.enter) {
            guard let submit = Self.submitAction(around: node) else { return .ignored }
            submit()
            return .handled
        }
        let extends = key.modifiers.contains(.shift)
        let modifiers = key.modifiers.subtracting(.shift)
        // The lines as they wrap, where the editor has a width to wrap them to.
        func layout() -> EditorLayout? {
            guard let state = node.cache as? EditorState, node.frame.size.columns > 0 else { return nil }
            return state.layout(width: node.frame.size.columns)
        }
        return edit(node, tree: tree) { text in
            let cursor = text.cursor
            // Moving by word or line reads the characters around the cursor, which nothing else needs.
            func characters() -> [Character] { Array(text.text) }
            switch (key.code, modifiers) {
            case (.character(let character), []):
                text.insert(String(character))
            case (.enter, _) where role == .document:
                text.insert("\n")
            case (.enter, _) where allowsNewlines && (key.modifiers.contains(.shift) || key.modifiers.contains(.alt)):
                text.insert("\n")
            case (.backspace, []):
                guard cursor > 0 || text.selection != nil else { return .handled }
                text.delete((cursor - 1)..<cursor)
            case (.backspace, .alt), (.backspace, .control), (.character("w"), .control):
                text.delete(Self.wordStart(before: cursor, in: characters())..<cursor)
            case (.delete, []), (.character("d"), .control):
                guard cursor < text.count || text.selection != nil else { return .handled }
                text.delete(cursor..<(cursor + 1))
            case (.character("d"), .alt), (.delete, .alt):
                let selection = text.selection
                text.delete(cursor..<Self.wordEnd(after: cursor, in: characters()))
                if selection == nil { text.cursor = cursor }
            // ⌘C and ⌘X copy and cut a selection, where the terminal sends them, as Ghostty does while it has nothing
            // selected of its own.
            case (.character("c"), .super), (.character("x"), .super):
                guard let selection = text.selection else { return .ignored }
                Clipboard.copy(text.string(in: selection))
                if key.code == .character("x") { text.delete(selection) }
            case (.character("u"), .control), (.backspace, .super):
                text.delete(Self.lineStart(of: cursor, in: characters())..<cursor)
            // Left and right end a selection at its own edge, as on the Mac.
            case (.left, []):
                let selection = extends ? nil : text.selection
                text.move(to: selection?.lowerBound ?? cursor - 1, extends: extends)
            case (.right, []):
                let selection = extends ? nil : text.selection
                text.move(to: selection?.upperBound ?? cursor + 1, extends: extends)
            case (.left, .alt), (.left, .control), (.character("b"), .alt):
                text.move(to: Self.wordStart(before: cursor, in: characters()), extends: extends)
            case (.right, .alt), (.right, .control), (.character("f"), .alt):
                text.move(to: Self.wordEnd(after: cursor, in: characters()), extends: extends)
            // ⌘ and Home and End take the line as it shows, and ⌃A and ⌃E the line up to a break, as on the Mac.
            case (.left, .super), (.home, []):
                let start = layout().map { $0.lines[$0.point(of: cursor).row].start }
                text.move(to: start ?? Self.lineStart(of: cursor, in: characters()), extends: extends)
            case (.right, .super), (.end, []):
                let end = layout().map { $0.offset(row: $0.point(of: cursor).row, column: .max) }
                text.move(to: end ?? Self.lineEnd(of: cursor, in: characters()), extends: extends)
            case (.character("a"), .control):
                text.move(to: Self.lineStart(of: cursor, in: characters()), extends: extends)
            case (.character("e"), .control):
                text.move(to: Self.lineEnd(of: cursor, in: characters()), extends: extends)
            case (.up, .super), (.home, .control):
                text.move(to: 0, extends: extends)
            case (.down, .super), (.end, .control):
                text.move(to: text.count, extends: extends)
            case (.up, []), (.down, []):
                guard let layout = layout() else { return .ignored }
                let point = layout.point(of: cursor), row = point.row + (key.code == .up ? -1 : 1)
                if row >= 0, row < layout.lines.count {
                    text.move(to: layout.offset(row: row, column: point.column), extends: extends)
                } else if extends || role == .document {
                    // Past the first or last line, a document's cursor goes to its start or end, and selecting there
                    // takes the rest of the text.
                    text.move(to: key.code == .up ? 0 : text.count, extends: extends)
                } else {
                    // At a field's first or last line, the arrow goes on to the app.
                    return .ignored
                }
            default:
                return .ignored
            }
            return .handled
        }
    }

    /// Makes an edit to the text as it is now, and writes back what changed: the app's text and selection, and the
    /// editor's own where the app keeps none.
    private func edit(_ node: Node, tree: ViewTree, _ change: (inout EditedText) -> KeyPress.Result)
        -> KeyPress.Result {
        let state = node.cache as? EditorState ?? EditorState()
        node.cache = state
        state.read(text.wrappedValue, selection: selection?.wrappedValue)
        var edited = EditedText(text: state.text, count: state.count, cursor: state.cursor, anchor: state.anchor)
        let result = change(&edited)
        guard result == .handled else { return result }
        let changed = edited.text != state.text
        state.take(edited)
        if changed { text.wrappedValue = edited.text }
        if let selection, selection.wrappedValue?.range != state.range {
            selection.wrappedValue = TextSelection(range: state.range)
        }
        tree.invalidate(node)
        return result
    }

    /// The action of the nearest `.onSubmit` around `node`.
    private static func submitAction(around node: Node) -> (@MainActor () -> Void)? {
        var current = node.parent
        while let next = current {
            if let submit = next.view as? any Submitting { return submit.action }
            current = next.parent
        }
        return nil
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
    /// Where a selection started, which Shift with a move sets, or nil with none. The selection runs from it to the
    /// cursor, on `selectionFill`, or in inverse without one.
    var anchor: Int?
    var selectionFill: Color?
    var prompt: Text?

    /// The characters selected, if any are.
    var selection: Range<Int>? { anchor.map { min($0, cursor)..<max($0, cursor) } }
    /// What's selected, or the cursor's place with nothing selected, as a binding holds it.
    var range: Range<Int> { selection ?? cursor..<cursor }

    /// Takes the app's text, and its selection where it keeps one. The editor's own cursor goes to the end when the
    /// text changed from outside, and otherwise stays within it. A selection the app places runs forward, with the
    /// cursor at its end.
    func read(_ text: String, selection bound: TextSelection?) {
        if text != self.text {
            self.text = text
            count = text.count
            cursor = count
            anchor = nil
            followsCursor = true
        }
        if let bound, bound.range != range {
            cursor = bound.range.upperBound
            anchor = bound.isInsertion ? nil : bound.range.lowerBound
            followsCursor = true
        }
        cursor = min(max(0, cursor), count)
        if anchor == cursor || anchor.map({ $0 < 0 || $0 > count }) ?? false { anchor = nil }
    }

    /// Takes an edit the editor made, and scrolls to its cursor if it moved anything.
    func take(_ edited: EditedText) {
        if edited.text != text || edited.cursor != cursor || edited.anchor != anchor { followsCursor = true }
        (text, count, cursor, anchor) = (edited.text, edited.count, edited.cursor, edited.anchor)
    }
    var scroll = 0
    /// The runs the app's line style gave the lines shown, by line number, for the editor's value and text they were
    /// made for. A line whose runs didn't spell it holds nil.
    var styled: (version: Int, text: String, lines: [Int: [Text.Run]?]) = (-1, "", [:])
    /// Whether the editor scrolls to keep the cursor in view, which it stops doing once the wheel scrolls it, until
    /// the next edit or move.
    var followsCursor = true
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

/// Text being edited, with its cursor and selection, which an edit changes as a value before the editor writes it back.
struct EditedText {
    private(set) var text: String
    /// How many characters the text has.
    private(set) var count: Int
    var cursor: Int
    var anchor: Int?

    var selection: Range<Int>? { anchor.map { min($0, cursor)..<max($0, cursor) } }

    /// Moves the cursor to `target`, extending the selection from where it was when `extends`, as Shift does, and
    /// otherwise ending it.
    mutating func move(to target: Int, extends: Bool) {
        anchor = extends ? anchor ?? cursor : nil
        cursor = min(max(0, target), count)
        if anchor == cursor { anchor = nil }
    }

    /// Puts `string` in place of the selection, or at the cursor, and moves the cursor past it.
    mutating func insert(_ string: String) {
        replace(selection ?? cursor..<cursor, with: string)
    }

    /// The characters in `range`.
    func string(in range: Range<Int>) -> String {
        let start = text.index(text.startIndex, offsetBy: range.lowerBound)
        return String(text[start..<text.index(start, offsetBy: range.count)])
    }

    /// Takes out the selection, or else the characters in `range`.
    mutating func delete(_ range: Range<Int>) {
        replace(selection ?? range, with: "")
    }

    /// Replaces the characters in `range` with `string`, and puts the cursor after it, with nothing selected.
    mutating func replace(_ range: Range<Int>, with string: String) {
        anchor = nil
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

    /// Whether `row` ends its line between breaks, rather than wrapping onto the next row, whose text then starts
    /// where its own ends.
    func endsLine(_ row: Int) -> Bool {
        row + 1 == lines.count || lines[row + 1].text.startIndex != lines[row].text.endIndex
    }

    /// The number of the line between breaks that `row` is part of, counted from the top.
    func lineNumber(of row: Int) -> Int {
        (0..<row).count { endsLine($0) }
    }

    /// The line between breaks that `row` is part of, and the character offset where it starts.
    func hardLine(of row: Int) -> (text: Substring, start: Int) {
        var (first, last) = (row, row)
        while first > 0, !endsLine(first - 1) { first -= 1 }
        while !endsLine(last) { last += 1 }
        let text = lines[first].text
        return (text.base[text.startIndex..<lines[last].text.endIndex], lines[first].start)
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
