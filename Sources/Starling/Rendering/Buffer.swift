/// The cells a frame draws, row after row. A cell holds a character and a style, which the buffer interns, so the
/// renderer compares cells as integers and drawing allocates nothing per cell. A buffer keeps its cells from frame
/// to frame, so a view that hasn't changed needn't draw again.
package final class Buffer {
    package private(set) var size: Size
    /// Where the terminal shows its cursor once the frame is drawn, or nil to hide it.
    package var cursor: Cursor?
    /// The node that placed the cursor, which hides it when it goes.
    var cursorOwner: Int?
    /// The terminal's title, as its tab or window shows it, or nil for the terminal's own.
    package var title: String?
    /// Whether the terminal's progress indicator shows, one that never ends.
    package var showsProgress = false
    /// The shape of the mouse pointer, or nil for the terminal's own.
    var pointerStyle: PointerStyle?
    /// The notifications to post with the next frame.
    var notifications: [TerminalNotification] = []
    /// The images the frame's placeholders show, which the renderer sends the terminal before any of their cells.
    var images: Set<TerminalImage> = []

    package var cells: [Cell]
    /// The rows drawn on since the renderer last read the buffer, so a frame compares only those.
    package var dirtyRows: [Bool]
    private(set) var styles: [Style] = [.plain]
    private var styleIndices: [Style: UInt32] = [.plain: 0]
    private(set) var graphemes: [String] = []
    private var graphemeIndices: [String: UInt32] = [:]
    /// The glyph of each image cell's placeholder drawn, by its row and column.
    private var placeholders: [Int: Glyph] = [:]
    /// How many styles and characters the tables hold before they're compacted.
    private var styleLimit = 4096, graphemeLimit = 4096

    package init(size: Size) {
        self.size = size
        cells = Array(repeating: .blank, count: max(0, size.columns * size.rows))
        dirtyRows = Array(repeating: true, count: max(0, size.rows))
    }

    package var bounds: Rect { Rect(origin: .zero, size: size) }

    /// Changes the buffer's size and clears it.
    package func resize(to size: Size) {
        self.size = size
        cells = Array(repeating: .blank, count: max(0, size.columns * size.rows))
        dirtyRows = Array(repeating: true, count: max(0, size.rows))
    }

    /// The ids of the images whose placeholders some cell shows.
    func shownImages() -> Set<UInt32> {
        let ids = imageIDs()
        var shown: Set<UInt32> = []
        for cell in cells { if let id = ids[Int(cell.style)] { shown.insert(id) } }
        return shown
    }

    /// For each style, the id of the image whose placeholders it draws, or nil for a style that draws none.
    func imageIDs() -> [UInt32?] {
        styles.map { style in
            guard style.attributes.contains(.placeholder), case .rgb(let red, let green, let blue) = style.foreground
            else { return nil }
            return UInt32(red) << 16 | UInt32(green) << 8 | UInt32(blue)
        }
    }

    /// The row and column of its image that a placeholder cell shows, from its diacritics.
    func placeholderPosition(of cell: Cell) -> Point? {
        guard cell.glyph.isInterned else { return nil }
        let scalars = graphemes[cell.glyph.index].unicodeScalars.dropFirst()
        guard let row = scalars.first.flatMap({ Diacritics.numbers[$0.value] }),
              let column = scalars.dropFirst().first.flatMap({ Diacritics.numbers[$0.value] })
        else { return nil }
        return Point(column: column, row: row)
    }

    /// Makes every cell blank in the terminal's own colors.
    package func clear() {
        cells.withUnsafeMutableBufferPointer { $0.update(repeating: .blank) }
        dirtyRows.withUnsafeMutableBufferPointer { $0.update(repeating: true) }
    }

    /// Makes the cells of `rect` blank in `style`, splitting any wide character across its edges.
    package func fill(_ rect: Rect, style: Style = .plain) {
        let rect = rect.intersection(bounds)
        guard !rect.isEmpty else { return }
        let cell = Cell(glyph: .space, style: intern(style))
        for row in rect.minRow..<rect.maxRow {
            dirtyRows[row] = true
            prepare(row: row, from: rect.minColumn, to: rect.maxColumn)
            let start = row * size.columns + rect.minColumn
            cells.withUnsafeMutableBufferPointer { cells in
                (cells.baseAddress! + start).update(repeating: cell, count: rect.size.columns)
            }
        }
    }

    /// Draws `text` on one row from `point`, within `clip` and the buffer, and returns the column after it. Text
    /// has no line breaks: a control draws nothing, and so does a character that would join the one before it.
    /// A wide character that would cross the clip's edge draws as a blank.
    @discardableResult
    package func draw(_ text: some StringProtocol, at point: Point, style: Style = .plain, clip: Rect? = nil) -> Int {
        drawText(text, at: point, style: style, clip: clip)
    }

    /// Draws a string as above, which a caller in another module reaches without going through generics.
    @discardableResult
    package func draw(_ text: String, at point: Point, style: Style = .plain, clip: Rect? = nil) -> Int {
        drawText(text, at: point, style: style, clip: clip)
    }

    private func drawText(_ text: some StringProtocol, at point: Point, style: Style, clip: Rect?) -> Int {
        let clip = (clip ?? bounds).intersection(bounds)
        guard point.row >= clip.minRow, point.row < clip.maxRow else {
            return point.column + ColumnWidth.of(text)
        }
        let style = intern(style)
        dirtyRows[point.row] = true
        let row = point.row * size.columns
        var column = point.column
        return text.utf8.withContiguousStorageIfAvailable { bytes in
            // Printable ASCII is one cell a byte, so a run of it is written without forming characters.
            func write(_ count: Int, from start: Int) {
                let first = max(column, clip.minColumn), last = min(column + count, clip.maxColumn)
                if first < last {
                    prepare(row: point.row, from: first, to: last)
                    for target in first..<last {
                        let byte = bytes[start + target - column]
                        cells[row + target] = Cell(glyph: Glyph(scalar: UInt32(byte), isWide: false), style: style)
                    }
                }
                column += count
            }
            // Most text is ASCII throughout, which needs no reader at all.
            let ascii = CharacterReader.printableASCII(in: bytes, from: 0)
            write(ascii, from: 0)
            guard ascii < bytes.count else { return column }
            var reader = CharacterReader(text.substring, utf8: bytes, at: ascii)
            while let (character, _) = reader.next() {
                column += draw(character, of: reader.text, at: Point(column: column, row: point.row), style: style,
                               clip: clip)
                let start = reader.offset
                write(reader.readPrintableASCII(), from: start)
            }
            return column
        } ?? drawContiguousCopy(of: text, at: point, style: styles[Int(style)], clip: clip)
    }

    /// Draws text that isn't stored as UTF-8, such as a string Foundation bridged, from a copy that is, since
    /// `String(text)` of a bridged string is the same bridged string.
    private func drawContiguousCopy(of text: some StringProtocol, at point: Point, style: Style, clip: Rect) -> Int {
        var copy = String(text)
        copy.makeContiguousUTF8()
        return drawText(copy, at: point, style: style, clip: clip)
    }

    /// Draws one character at `point` within `clip`, and returns its width.
    private func draw(_ character: TerminalCharacter, of text: Substring, at point: Point, style: UInt32,
                      clip: Rect) -> Int {
        let width = character.width, column = point.column
        guard width > 0, column < clip.maxColumn else { return width }
        if column < clip.minColumn {
            // The right half of a wide character that starts left of the clip shows as a blank.
            if column + width > clip.minColumn { put(.space, width: 1, style: style, at: clip.minColumn, row: point.row) }
        } else if column + width > clip.maxColumn {
            put(.space, width: 1, style: style, at: column, row: point.row)
        } else {
            let glyph = switch character {
            case .ascii(let byte): Glyph(scalar: UInt32(byte), isWide: false)
            case .scalar(let scalar): Glyph(scalar: scalar.value, isWide: width == 2)
            case .cluster(let range, _): glyph(interning: String(text[range]), isWide: width == 2)
            }
            put(glyph, width: width, style: style, at: column, row: point.row)
        }
        return width
    }

    /// Draws an image's placeholders in `cells` of it, an image whose top left is at `origin`. Each placeholder is a
    /// cell's row and column in the image, the same for every image, so each is interned once.
    func drawPlaceholders(_ cells: Rect, at origin: Point, style: Style) {
        let style = intern(style)
        for row in cells.minRow..<cells.maxRow {
            let bufferRow = origin.row + row
            dirtyRows[bufferRow] = true
            prepare(row: bufferRow, from: origin.column + cells.minColumn, to: origin.column + cells.maxColumn)
            for column in cells.minColumn..<cells.maxColumn {
                let key = row << 16 | column
                var glyph = placeholders[key]
                if glyph == nil {
                    glyph = self.glyph(interning: TerminalImage.placeholder(row: row, column: column), isWide: false)
                    placeholders[key] = glyph
                }
                self.cells[bufferRow * size.columns + origin.column + column] = Cell(glyph: glyph!, style: style)
            }
        }
    }

    /// The character in a cell, which is nil for the right half of a wide one.
    package func character(at point: Point) -> Character? {
        let glyph = cells[point.row * size.columns + point.column].glyph
        return character(for: glyph)
    }

    /// The style of the cell at `point`, as a terminal shows it, without the marks Starling keeps for itself, such as an
    /// image's placeholder.
    package func style(at point: Point) -> Style {
        style(numbered: cells[point.row * size.columns + point.column].style)
    }

    /// The style the buffer numbers `number`, as a terminal shows it.
    package func style(numbered number: UInt32) -> Style {
        var style = styles[Int(number)]
        style.attributes.remove(.placeholder)
        return style
    }

    /// The characters of a row, with each wide one once, for tests and snapshots.
    package func text(ofRow row: Int) -> String {
        var text = ""
        for column in 0..<size.columns {
            if let character = character(at: Point(column: column, row: row)) { text.append(character) }
        }
        return text
    }

    // MARK: Interning

    func intern(_ style: Style) -> UInt32 {
        if let index = styleIndices[style] { return index }
        let index = UInt32(styles.count)
        styles.append(style)
        styleIndices[style] = index
        return index
    }

    /// The glyph of a character of several scalars, which the buffer interns.
    private func glyph(interning text: String, isWide: Bool) -> Glyph {
        if let index = graphemeIndices[text] { return Glyph(internedAt: Int(index), isWide: isWide) }
        let index = graphemes.count
        graphemes.append(text)
        graphemeIndices[text] = UInt32(index)
        return Glyph(internedAt: index, isWide: isWide)
    }

    package func character(for glyph: Glyph) -> Character? {
        if glyph == .continuation { return nil }
        if glyph.isInterned { return Character(graphemes[glyph.index]) }
        return Character(Unicode.Scalar(glyph.scalar)!)
    }

    /// Interns afresh only the styles and characters the buffer holds, once either table has grown past what a
    /// screen needs, so motion that makes a new color each frame doesn't grow them without end. `front` holds the
    /// same cells, and they're renumbered alike. Returns whether it did.
    package func compact(alongside front: inout [Cell]) -> Bool {
        guard styles.count > styleLimit || graphemes.count > graphemeLimit else { return false }
        var styleMap: [UInt32: UInt32] = [:], graphemeMap: [Int: Int] = [:]
        var newStyles: [Style] = [.plain], newGraphemes: [String] = []
        styleMap[0] = 0
        for cell in cells {
            if styleMap[cell.style] == nil {
                styleMap[cell.style] = UInt32(newStyles.count)
                newStyles.append(styles[Int(cell.style)])
            }
            if cell.glyph.isInterned, graphemeMap[cell.glyph.index] == nil {
                graphemeMap[cell.glyph.index] = newGraphemes.count
                newGraphemes.append(graphemes[cell.glyph.index])
            }
        }
        func renumber(_ cell: Cell) -> Cell {
            // A cell the terminal hasn't been told keeps its sentinel.
            guard cell.glyph != .unknown else { return cell }
            var glyph = cell.glyph
            if glyph.isInterned {
                guard let index = graphemeMap[glyph.index] else { return Cell(glyph: .unknown, style: 0) }
                glyph = Glyph(internedAt: index, isWide: glyph.isWide)
            }
            return Cell(glyph: glyph, style: styleMap[cell.style] ?? 0)
        }
        for index in cells.indices { cells[index] = renumber(cells[index]) }
        for index in front.indices { front[index] = renumber(front[index]) }
        styles = newStyles
        styleIndices = Dictionary(uniqueKeysWithValues: newStyles.enumerated().map { ($1, UInt32($0)) })
        graphemes = newGraphemes
        placeholders.removeAll()
        graphemeIndices = Dictionary(uniqueKeysWithValues: newGraphemes.enumerated().map { ($1, UInt32($0)) })
        // A screen that needs this many keeps them until the tables double, so it isn't compacted every frame.
        styleLimit = max(4096, 2 * styles.count)
        graphemeLimit = max(4096, 2 * graphemes.count)
        return true
    }

    // MARK: Cells

    /// Writes a glyph that fits within the row, splitting any wide character it overwrites half of.
    private func put(_ glyph: Glyph, width: Int, style: UInt32, at column: Int, row: Int) {
        prepare(row: row, from: column, to: column + width)
        let index = row * size.columns + column
        cells[index] = Cell(glyph: glyph, style: style)
        if width == 2 { cells[index + 1] = Cell(glyph: .continuation, style: style) }
    }

    /// Readies the cells from `start` to `end` on a row to be overwritten: a wide character that starts before
    /// them or ends after them loses its other half, which becomes a blank in its style.
    private func prepare(row: Int, from start: Int, to end: Int) {
        let base = row * size.columns
        if start > 0, cells[base + start].glyph == .continuation {
            cells[base + start - 1].glyph = .space
        }
        if end < size.columns, cells[base + end].glyph == .continuation {
            cells[base + end].glyph = .space
        }
    }
}

/// Where the terminal shows its cursor.
package struct Cursor: Hashable, Sendable {
    package var position: Point
    /// Whether the terminal blinks it, which costs the app no frames.
    package var blinks: Bool

    package init(position: Point, blinks: Bool = false) {
        self.position = position
        self.blinks = blinks
    }
}
