import Foundation
import Starling

/// A terminal that reads back what a renderer writes, so a test can render any buffer at any size and compare the
/// cells a terminal would show. It understands what Starling writes: text, cursor moves, erasing, scrolling within
/// margins, SGR, OSC 8 links and the modes, and what tmux writes besides, its character sets among them. It places
/// each character in the cells its column width says, as a terminal with grapheme clustering does.
public struct TestTerminal {
    /// The cursor's shapes DECSCUSR sets, which a terminal draws whichever an app asks for.
    package enum CursorShape { case block, underline, bar }

    public private(set) var size: Size
    /// Where the cursor is, and whether it shows.
    public private(set) var cursorPosition = Point.zero
    public private(set) var isCursorVisible = true
    package private(set) var cursorShape: CursorShape?
    public private(set) var cursorBlinks = false
    /// Whether writing past the last column wraps to the next row, which Starling turns off.
    private(set) var autowrap = true
    /// Whether a frame is being held with synchronized output.
    package private(set) var isSynchronizing = false
    /// Whether the program is on the alternate screen, and how many times it entered it, with `CSI ? 1049 h`. The
    /// test terminal keeps one screen's cells for both.
    public private(set) var isOnAlternateScreen = false
    public private(set) var alternateScreenEntries = 0
    /// Every byte the terminal has read, for a test that measures what a frame costs.
    public private(set) var bytesRead = 0
    /// The title its tab shows, which OSC 2 sets, or nil for its own, and the titles `CSI 22 t` saved.
    public private(set) var title: String?
    private var savedTitles: [String?] = []
    /// Whether its progress indicator shows, as OSC 9;4 sets it.
    public private(set) var showsProgress = false
    /// The pointer's shape as OSC 22 last named it, which is empty for the terminal's own, or nil if nothing has
    /// named one.
    public private(set) var pointerShape: String?
    /// The desktop notifications it posted, from OSC 9, 99 or 777, as its title and body.
    public private(set) var notifications: [(title: String, body: String)] = []
    /// The id of each kitty image it was sent, in order, once for each time it was sent, and of each it was told to
    /// delete.
    public private(set) var imagesSent: [UInt32] = []
    public private(set) var imagesDeleted: [UInt32] = []
    /// An OSC 99 notification still being written, by its identifier.
    private var pendingNotifications: [String: (title: String, body: String)] = [:]

    private var cells: [TestCell]
    /// The cells of the buffer `show(_:)` last took, as the buffer numbers them, and the styles it took by number.
    private var shown: [Cell] = []
    private var shownStyles: [Style?] = []
    private var pen = Style.plain
    /// The rows and columns scrolling moves, which DECSTBM and DECSLRM set, or nil for the whole screen.
    private var scrollRows: ClosedRange<Int>?
    private var scrollColumns: ClosedRange<Int>?
    /// Mode 69, under which `CSI s` sets the left and right margins.
    private var hasLeftRightMargins = false
    private var state = State.ground
    /// The character sets G0 and G1, and whether SO has shifted to G1, as tmux draws lines in DEC's special graphics
    /// where it can't count on UTF-8.
    private var charsets: (g0: Charset, g1: Charset) = (.ascii, .ascii)
    private var isShifted = false
    private var sequence: [UInt8] = []
    private var text: [UInt8] = []

    public init(size: Size) {
        self.size = size
        cells = Array(repeating: .blank, count: size.columns * size.rows)
    }

    /// Changes the size as a window's resize does, keeping the cells that still fit at the top left.
    public mutating func resize(to newSize: Size) {
        var resized = Array(repeating: TestCell.blank, count: newSize.columns * newSize.rows)
        for row in 0..<min(size.rows, newSize.rows) {
            for column in 0..<min(size.columns, newSize.columns) {
                resized[row * newSize.columns + column] = cells[row * size.columns + column]
            }
            // A wide character the new edge cuts in half is gone.
            if newSize.columns < size.columns, newSize.columns > 0,
               resized[row * newSize.columns + newSize.columns - 1].width == 2 {
                resized[row * newSize.columns + newSize.columns - 1] = .blank
            }
        }
        cells = resized
        size = newSize
        scrollRows = nil
        scrollColumns = nil
        cursorPosition = Point(column: min(cursorPosition.column, max(0, newSize.columns - 1)),
                               row: min(cursorPosition.row, max(0, newSize.rows - 1)))
    }

    /// Takes the cells and the cursor a buffer holds straight from it, rather than from the bytes a renderer writes,
    /// comparing only the rows drawn on since, so a test of what views draw needn't write and read bytes. Starling's
    /// own tests prove the bytes show the same.
    package mutating func show(_ buffer: Buffer) {
        if size != buffer.size || shown.count != buffer.cells.count {
            size = buffer.size
            cells = Array(repeating: .blank, count: size.columns * size.rows)
            shown = Array(repeating: .unknown, count: buffer.cells.count)
            buffer.dirtyRows = Array(repeating: true, count: size.rows)
        }
        let columns = size.columns
        for row in 0..<size.rows where buffer.dirtyRows[row] {
            buffer.dirtyRows[row] = false
            for column in 0..<columns {
                let index = row * columns + column, cell = buffer.cells[index]
                guard cell != shown[index] else { continue }
                shown[index] = cell
                let number = Int(cell.style)
                if number >= shownStyles.count { shownStyles += Array(repeating: nil, count: number + 1 - shownStyles.count) }
                let style = shownStyles[number] ?? buffer.style(numbered: cell.style)
                shownStyles[number] = style
                if cell.glyph == .continuation {
                    cells[index] = TestCell(character: nil, width: 0, style: style)
                } else {
                    let isWide = column + 1 < columns && buffer.cells[index + 1].glyph == .continuation
                    cells[index] = TestCell(character: buffer.character(for: cell.glyph), width: isWide ? 2 : 1,
                                            style: style)
                }
            }
        }
        if buffer.compact(alongside: &shown) { shownStyles.removeAll() }
        let cursor = buffer.cursor.flatMap { Rect(origin: .zero, size: size).contains($0.position) ? $0 : nil }
        isCursorVisible = cursor != nil
        if let cursor {
            cursorPosition = cursor.position
            cursorBlinks = cursor.blinks
        }
    }

    /// Reads bytes as a terminal would.
    public mutating func read(_ bytes: some Sequence<UInt8>) {
        for byte in bytes {
            bytesRead += 1
            read(byte)
        }
        // A read can end partway through a character, so its first bytes wait for the rest.
        let partial = text.suffix(partialCharacterLength)
        text.removeLast(partial.count)
        flushText()
        text.append(contentsOf: partial)
    }

    /// How many bytes at the end of the text begin a character whose other bytes haven't arrived.
    private var partialCharacterLength: Int {
        for length in 1...3 where length <= text.count && text[text.count - length] & 0xc0 != 0x80 {
            let lead = text[text.count - length]
            let needed = lead >= 0xf0 ? 4 : lead >= 0xe0 ? 3 : lead >= 0xc0 ? 2 : 1
            return needed > length ? length : 0
        }
        return 0
    }

    /// The character in a cell, which is nil for the right half of a wide one.
    public func character(at point: Point) -> Character? {
        cells[point.row * size.columns + point.column].character
    }

    public func style(at point: Point) -> Style {
        cells[point.row * size.columns + point.column].style
    }

    /// The parts of a cell's style that show, which on a blank are its fill and what shows on one, such as an
    /// underline, so a blank shows alike however the bytes cleared it.
    package func visibleStyle(at point: Point) -> Style {
        cells[point.row * size.columns + point.column].visibleStyle
    }

    /// Where `text` first shows, reading from the top, as the cell its first character starts in.
    public func point(of text: String) -> Point? { points(of: text, first: true).first }

    /// Everywhere `text` shows, reading from the top.
    public func points(of text: String) -> [Point] { points(of: text, first: false) }

    private func points(of text: String, first: Bool) -> [Point] {
        let wanted = Array(text)
        guard !wanted.isEmpty else { return [] }
        var found: [Point] = []
        var row: [(character: Character, column: Int)] = []
        for line in 0..<size.rows {
            row.removeAll(keepingCapacity: true)
            for column in 0..<size.columns {
                if let character = character(at: Point(column: column, row: line)) { row.append((character, column)) }
            }
            var start = 0
            while start + wanted.count <= row.count {
                if row[start].character == wanted[0], (1..<wanted.count).allSatisfy({ row[start + $0].character == wanted[$0] }) {
                    found.append(Point(column: row[start].column, row: line))
                    if first { return found }
                    start += wanted.count
                } else {
                    start += 1
                }
            }
        }
        return found
    }

    /// The characters of a row, with each wide one once.
    public func text(ofRow row: Int) -> String {
        String((0..<size.columns).compactMap { character(at: Point(column: $0, row: row)) })
    }

    /// Every row, top to bottom, without the blanks that end each row or the empty rows that end the screen.
    public var screen: String {
        var screen = "", newlines = 0
        for row in 0..<size.rows {
            let start = row * size.columns
            // The row ends at its last cell that isn't blank, found before any of it is written.
            var end = start + size.columns
            while end > start, cells[end - 1].character == " " || cells[end - 1].character == nil { end -= 1 }
            guard end > start else { continue }
            // Empty rows count only once something follows them.
            screen += String(repeating: "\n", count: row - newlines)
            newlines = row
            for cell in cells[start..<end] { if let character = cell.character { screen.append(character) } }
        }
        return screen
    }

    /// The first cell where this terminal shows something other than `buffer`, or nil when they look the same. A
    /// blank's style counts only for what shows on a blank.
    package func firstDifference(from buffer: Buffer) -> Point? {
        guard buffer.size == size else { return .zero }
        for row in 0..<size.rows {
            for column in 0..<size.columns {
                let point = Point(column: column, row: row)
                let theirs = TestCell(character: buffer.character(at: point), width: 1, style: buffer.style(at: point))
                if !cells[row * size.columns + column].looksLike(theirs) { return point }
            }
        }
        return nil
    }

    /// Whether this terminal shows the same cells as another.
    package func looksLike(_ other: TestTerminal) -> Bool {
        guard size == other.size else { return false }
        for index in cells.indices where !cells[index].looksLike(other.cells[index]) { return false }
        return true
    }

    // MARK: Reading

    private enum State {
        case ground, escape, csi, string, stringEscape
        /// An escape with an intermediate byte, such as `ESC ( 0`, waiting for its final byte.
        case escapeIntermediate(UInt8)
    }

    private enum Charset {
        case ascii, specialGraphics

        /// DEC's special graphics, which draw lines and a few symbols in place of `_` and the lowercase letters.
        static let graphics: [Character: Character] = Dictionary(uniqueKeysWithValues: zip(
            "_`abcdefghijklmnopqrstuvwxyz{|}~", " ◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·"))
    }

    private mutating func read(_ byte: UInt8) {
        switch state {
        case .ground:
            if byte >= 0x20 && byte != 0x7f {
                text.append(byte)
                return
            }
            flushText()
            switch byte {
            case 0x1b: state = .escape
            case 0x0d: cursorPosition.column = 0
            case 0x0a: lineFeed()
            case 0x08: cursorPosition.column = max(0, cursorPosition.column - 1)
            case 0x0e: isShifted = true
            case 0x0f: isShifted = false
            default: break
            }
        case .escape:
            sequence.removeAll(keepingCapacity: true)
            switch byte {
            case 0x20...0x2f: state = .escapeIntermediate(byte)
            case UInt8(ascii: "["): state = .csi
            case UInt8(ascii: "]"), UInt8(ascii: "P"), UInt8(ascii: "_"), UInt8(ascii: "^"), UInt8(ascii: "X"):
                sequence.append(byte)
                state = .string
            case UInt8(ascii: "M"):
                state = .ground
                reverseIndex()
            default: state = .ground
            }
        case .csi:
            if byte >= 0x40 && byte <= 0x7e {
                state = .ground
                dispatchCSI(final: byte)
            } else if byte == 0x18 || byte == 0x1a {
                state = .ground
            } else {
                sequence.append(byte)
            }
        case .string:
            switch byte {
            case 0x07:
                state = .ground
                dispatchString()
            case 0x1b: state = .stringEscape
            case 0x18, 0x1a: state = .ground
            default: sequence.append(byte)
            }
        case .stringEscape:
            state = .ground
            dispatchString()
            if byte != UInt8(ascii: "\\") {
                state = .escape
                read(byte)
            }
        case .escapeIntermediate(let intermediate):
            // More intermediates can come before the final byte.
            guard !(0x20...0x2f).contains(byte) else { return }
            state = .ground
            let charset: Charset = byte == UInt8(ascii: "0") ? .specialGraphics : .ascii
            if intermediate == UInt8(ascii: "(") { charsets.g0 = charset }
            if intermediate == UInt8(ascii: ")") { charsets.g1 = charset }
        }
    }

    private mutating func flushText() {
        guard !text.isEmpty else { return }
        defer { text.removeAll(keepingCapacity: true) }
        let isGraphics = (isShifted ? charsets.g1 : charsets.g0) == .specialGraphics
        for character in String(decoding: text, as: UTF8.self) {
            let character = isGraphics ? Charset.graphics[character] ?? character : character
            let width = ColumnWidth.of(character)
            guard width > 0 else { continue }
            if cursorPosition.column + width > size.columns {
                guard autowrap else {
                    // Without autowrap, a character past the edge overwrites the last cell.
                    if width == 1, size.columns > 0 {
                        cursorPosition.column = size.columns - 1
                        place(character, width: 1)
                        cursorPosition.column = size.columns - 1
                    }
                    continue
                }
                cursorPosition.column = 0
                lineFeed()
            }
            place(character, width: width)
            cursorPosition.column = min(cursorPosition.column + width, size.columns - (autowrap ? 0 : 1))
        }
    }

    private mutating func place(_ character: Character, width: Int) {
        let row = cursorPosition.row, column = cursorPosition.column
        prepare(row: row, from: column, to: min(column + width, size.columns))
        cells[row * size.columns + column] = TestCell(character: character, width: width, style: pen)
        if width == 2, column + 1 < size.columns {
            cells[row * size.columns + column + 1] = TestCell(character: nil, width: 0, style: pen)
        }
    }

    /// Readies the cells from `start` to `end` on a row to be overwritten: a wide character that starts before them
    /// or ends after them loses its other half, as a terminal blanks it.
    private mutating func prepare(row: Int, from start: Int, to end: Int) {
        let base = row * size.columns
        if start > 0, start < size.columns, cells[base + start].width == 0 {
            cells[base + start - 1] = TestCell(character: " ", width: 1, style: cells[base + start - 1].style)
        }
        if end < size.columns, cells[base + end].width == 0 {
            cells[base + end] = TestCell(character: " ", width: 1, style: cells[base + end].style)
        }
    }

    private mutating func lineFeed() {
        if cursorPosition.row == (scrollRows?.upperBound ?? size.rows - 1) {
            scroll(by: 1)
        } else if cursorPosition.row + 1 < size.rows {
            cursorPosition.row += 1
        }
    }

    /// RI: up a row, or at the top margin, everything within the margins down a row.
    private mutating func reverseIndex() {
        if cursorPosition.row == (scrollRows?.lowerBound ?? 0) {
            scroll(by: -1)
        } else if cursorPosition.row > 0 {
            cursorPosition.row -= 1
        }
    }

    /// Moves what's within the margins up `lines`, or down for a negative count, and fills the rows it leaves with
    /// blanks in the pen's background.
    private mutating func scroll(by lines: Int) {
        guard size.rows > 0, size.columns > 0 else { return }
        let rows = scrollRows ?? 0...(size.rows - 1), columns = scrollColumns ?? 0...(size.columns - 1)
        for row in rows { prepare(row: row, from: columns.lowerBound, to: columns.upperBound + 1) }
        let blank = TestCell(character: " ", width: 1, style: Style(background: pen.background))
        let order = lines > 0 ? Array(rows) : rows.reversed()
        for row in order {
            let source = row + lines
            for column in columns {
                cells[row * size.columns + column] = rows.contains(source) ? cells[source * size.columns + column] : blank
            }
        }
    }

    private mutating func dispatchCSI(final: UInt8) {
        let isPrivate = sequence.first == UInt8(ascii: "?")
        let intermediate = sequence.last.flatMap { (0x20...0x2f).contains($0) ? $0 : nil }
        let numbers = String(decoding: sequence.filter { (0x30...0x3b).contains($0) }, as: UTF8.self)
            .split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        func parameter(_ index: Int, default value: Int) -> Int {
            index < numbers.count && numbers[index] != 0 ? numbers[index] : value
        }
        let lastColumn = max(0, size.columns - 1), lastRow = max(0, size.rows - 1)
        switch final {
        case UInt8(ascii: "H"), UInt8(ascii: "f"):
            cursorPosition = Point(column: min(parameter(1, default: 1) - 1, lastColumn),
                                   row: min(parameter(0, default: 1) - 1, lastRow))
        case UInt8(ascii: "A"): cursorPosition.row = max(0, cursorPosition.row - parameter(0, default: 1))
        case UInt8(ascii: "B"): cursorPosition.row = min(lastRow, cursorPosition.row + parameter(0, default: 1))
        case UInt8(ascii: "C"): cursorPosition.column = min(lastColumn, cursorPosition.column + parameter(0, default: 1))
        case UInt8(ascii: "D"): cursorPosition.column = max(0, cursorPosition.column - parameter(0, default: 1))
        case UInt8(ascii: "G"): cursorPosition.column = min(lastColumn, parameter(0, default: 1) - 1)
        case UInt8(ascii: "d"): cursorPosition.row = min(lastRow, parameter(0, default: 1) - 1)
        case UInt8(ascii: "K"):
            let row = cursorPosition.row
            let range = switch parameter(0, default: 0) {
            case 0: cursorPosition.column..<size.columns
            case 1: 0..<(cursorPosition.column + 1)
            default: 0..<size.columns
            }
            erase(row: row, columns: range)
        case UInt8(ascii: "J"):
            switch parameter(0, default: 0) {
            case 0:
                erase(row: cursorPosition.row, columns: cursorPosition.column..<size.columns)
                for row in (cursorPosition.row + 1)..<max(cursorPosition.row + 1, size.rows) {
                    erase(row: row, columns: 0..<size.columns)
                }
            case 1:
                for row in 0..<cursorPosition.row { erase(row: row, columns: 0..<size.columns) }
                erase(row: cursorPosition.row, columns: 0..<(cursorPosition.column + 1))
            default:
                for row in 0..<size.rows { erase(row: row, columns: 0..<size.columns) }
            }
        case UInt8(ascii: "X"):
            let start = cursorPosition.column
            erase(row: cursorPosition.row, columns: start..<min(size.columns, start + parameter(0, default: 1)))
        case UInt8(ascii: "m"):
            applySGR(numbers.isEmpty ? [0] : numbers)
        case UInt8(ascii: "r") where !isPrivate && intermediate == nil:
            let top = parameter(0, default: 1) - 1, bottom = min(parameter(1, default: size.rows), size.rows) - 1
            guard top < bottom else { return }
            scrollRows = top == 0 && bottom == size.rows - 1 ? nil : top...bottom
            cursorPosition = .zero
        case UInt8(ascii: "s") where !isPrivate && intermediate == nil && hasLeftRightMargins:
            let left = parameter(0, default: 1) - 1, right = min(parameter(1, default: size.columns), size.columns) - 1
            guard left < right else { return }
            scrollColumns = left == 0 && right == size.columns - 1 ? nil : left...right
            cursorPosition = .zero
        case UInt8(ascii: "S") where !isPrivate && intermediate == nil:
            scroll(by: parameter(0, default: 1))
        case UInt8(ascii: "T") where !isPrivate && intermediate == nil:
            scroll(by: -parameter(0, default: 1))
        case UInt8(ascii: "t") where !isPrivate && intermediate == nil:
            // XTWINOPS 22 saves the title and 23 puts it back.
            switch parameter(0, default: 0) {
            case 22: savedTitles.append(title)
            case 23: if let saved = savedTitles.popLast() { title = saved }
            default: break
            }
        case UInt8(ascii: "q") where intermediate == UInt8(ascii: " "):
            let code = parameter(0, default: 0)
            cursorShape = switch code {
            case 1, 2: .block
            case 3, 4: .underline
            case 5, 6: .bar
            default: nil
            }
            cursorBlinks = code % 2 == 1
        case UInt8(ascii: "h"), UInt8(ascii: "l"):
            guard isPrivate else { return }
            let on = final == UInt8(ascii: "h")
            for mode in numbers {
                switch mode {
                case 7: autowrap = on
                case 25: isCursorVisible = on
                case 2026: isSynchronizing = on
                case 1049:
                    if on { alternateScreenEntries += 1 }
                    isOnAlternateScreen = on
                case 69:
                    hasLeftRightMargins = on
                    if !on { scrollColumns = nil }
                default: break
                }
            }
        default:
            break
        }
    }

    private mutating func erase(row: Int, columns: Range<Int>) {
        guard row < size.rows, !columns.isEmpty else { return }
        prepare(row: row, from: columns.lowerBound, to: columns.upperBound)
        // Erasing fills with the pen's background alone, as terminals with background color erase do.
        let blank = TestCell(character: " ", width: 1, style: Style(background: pen.background))
        for column in columns.clamped(to: 0..<size.columns) { cells[row * size.columns + column] = blank }
    }

    private mutating func applySGR(_ numbers: [Int]) {
        var index = 0
        func color(at index: inout Int) -> Color {
            guard index + 1 < numbers.count else { return .default }
            if numbers[index + 1] == 5, index + 2 < numbers.count {
                index += 2
                return .palette(UInt8(clamping: numbers[index]))
            }
            if numbers[index + 1] == 2, index + 4 < numbers.count {
                defer { index += 4 }
                return .rgb(UInt8(clamping: numbers[index + 2]), UInt8(clamping: numbers[index + 3]),
                            UInt8(clamping: numbers[index + 4]))
            }
            return .default
        }
        while index < numbers.count {
            let number = numbers[index]
            switch number {
            case 0:
                let link = pen.link
                pen = .plain
                pen.link = link
            case 1: pen.attributes.insert(.bold)
            case 2: pen.attributes.insert(.dim)
            case 3: pen.attributes.insert(.italic)
            case 4: pen.attributes.insert(.underline)
            case 7: pen.attributes.insert(.inverse)
            case 9: pen.attributes.insert(.strikethrough)
            case 22: pen.attributes.subtract([.bold, .dim])
            case 23: pen.attributes.remove(.italic)
            case 24: pen.attributes.remove(.underline)
            case 27: pen.attributes.remove(.inverse)
            case 29: pen.attributes.remove(.strikethrough)
            case 30...37: pen.foreground = .palette(UInt8(number - 30))
            case 38: pen.foreground = color(at: &index)
            case 39: pen.foreground = .default
            case 40...47: pen.background = .palette(UInt8(number - 40))
            case 48: pen.background = color(at: &index)
            case 49: pen.background = .default
            case 90...97: pen.foreground = .palette(UInt8(number - 90 + 8))
            case 100...107: pen.background = .palette(UInt8(number - 100 + 8))
            default: break
            }
            index += 1
        }
    }

    private mutating func dispatchString() {
        // A kitty image's first chunk says to transmit it and names it, and the chunks after it say neither.
        if sequence.starts(with: "_G".utf8) {
            let keys = sequence.dropFirst(2).prefix { $0 != UInt8(ascii: ";") }.split(separator: UInt8(ascii: ","))
            let id = keys.first { $0.starts(with: "i=".utf8) }.flatMap { UInt32(String(decoding: $0.dropFirst(2), as: UTF8.self)) }
            if let id, keys.contains(where: { $0.elementsEqual("a=T".utf8) }) { imagesSent.append(id) }
            if let id, keys.contains(where: { $0.elementsEqual("a=d".utf8) }) { imagesDeleted.append(id) }
            return
        }
        if sequence.starts(with: "]2;".utf8) {
            let text = String(decoding: sequence.dropFirst(3), as: UTF8.self)
            title = text.isEmpty ? nil : text
            return
        }
        if sequence.starts(with: "]22;".utf8) {
            pointerShape = String(decoding: sequence.dropFirst(4), as: UTF8.self)
            return
        }
        if sequence.starts(with: "]9;4;".utf8) {
            showsProgress = sequence.dropFirst(5).first.map { $0 != UInt8(ascii: "0") } ?? false
            return
        }
        if sequence.starts(with: "]9;".utf8) {
            notifications.append(("", String(decoding: sequence.dropFirst(3), as: UTF8.self)))
            return
        }
        if sequence.starts(with: "]777;notify;".utf8) {
            let fields = String(decoding: sequence.dropFirst(12), as: UTF8.self).split(separator: ";", maxSplits: 1,
                                                                                         omittingEmptySubsequences: false)
            notifications.append((String(fields[0]), fields.count > 1 ? String(fields[1]) : ""))
            return
        }
        if sequence.starts(with: "]99;".utf8) {
            // "]99;i=1:d=0:e=1;title" then "]99;i=1:p=body:e=1;body", base64 where e=1.
            let text = String(decoding: sequence.dropFirst(4), as: UTF8.self)
            guard let separator = text.firstIndex(of: ";") else { return }
            var keys: [String: String] = [:]
            for pair in text[..<separator].split(separator: ":") {
                let parts = pair.split(separator: "=", maxSplits: 1)
                if parts.count == 2 { keys[String(parts[0])] = String(parts[1]) }
            }
            var payload = String(text[text.index(after: separator)...])
            if keys["e"] == "1", let data = Data(base64Encoded: payload) { payload = String(decoding: data, as: UTF8.self) }
            let id = keys["i"] ?? ""
            var notification = pendingNotifications[id] ?? ("", "")
            if keys["p"] == "body" { notification.body += payload } else { notification.title += payload }
            if keys["d"] == "0" {
                pendingNotifications[id] = notification
            } else {
                pendingNotifications[id] = nil
                notifications.append(notification)
            }
            return
        }
        // OSC 8: "]8;parameters;URL", where an empty URL ends the link.
        guard sequence.starts(with: "]8;".utf8) else { return }
        let body = sequence.dropFirst(3)
        guard let separator = body.firstIndex(of: UInt8(ascii: ";")) else { return }
        let target = String(decoding: body[(separator + 1)...], as: UTF8.self)
        pen.link = target.isEmpty ? nil : target
    }
}

/// A cell of a test terminal: a character, nil for the right half of a wide one, its width and its style.
private struct TestCell: Equatable {
    var character: Character?
    var width: Int
    var style: Style

    static let blank = TestCell(character: " ", width: 1, style: .plain)

    /// Whether the cell shows what `other` does: the same character, in a style that shows the same.
    func looksLike(_ other: TestCell) -> Bool {
        character == other.character && (style == other.style || visibleStyle == other.visibleStyle)
    }

    /// The parts of the style that show: all of them on a character, and on a blank only the fill, and what
    /// shows on a blank, such as an underline, in the foreground it draws in.
    var visibleStyle: Style {
        guard character == " " else { return style }
        let shows = style.attributes.intersection([.underline, .strikethrough, .inverse])
        var visible = Style(background: style.background, attributes: shows, link: style.link)
        // An underline, a strike or inverse draws in the foreground, which dim mixes toward the fill.
        if !shows.isEmpty {
            visible.foreground = style.foreground
            visible.attributes.formUnion(style.attributes.intersection(.dim))
        }
        return visible
    }
}
