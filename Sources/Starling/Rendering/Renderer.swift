/// Turns a buffer into the bytes that make a terminal show it. It keeps the cells the terminal shows, and each frame
/// writes only the cells that changed, in as few bytes as it can, inside synchronized output where the terminal
/// has it.
public struct Renderer {
    /// How many colors the terminal draws. Each style's colors are brought down to it.
    public var colorDepth: ColorDepth {
        didSet { if colorDepth != oldValue { frontSize = nil } }
    }
    /// Whether the terminal holds a frame until it's whole, with mode 2026.
    public var synchronizedOutput: Bool

    /// The cells the terminal shows, as the buffer numbers them.
    private var front: [Cell] = []
    private var frontSize: Size?
    private var buffer: ObjectIdentifier?
    /// The SGR sequence for each of the buffer's styles, as the terminal's colors draw it.
    private var sequences: [[UInt8]?] = []
    /// The style the terminal writes with, or nil when it isn't known.
    private var pen: UInt32?
    /// The link the terminal writes with.
    private var link: String?
    /// Where the terminal's cursor is, or nil when it isn't known.
    private var position: Point?
    /// The cursor the terminal shows, or nil while it's hidden.
    private var cursor: Cursor?
    /// The images the terminal keeps, by id, until the renderer deletes them.
    private var storedImages: [UInt32: StoredImage] = [:]
    /// The bytes the terminal keeps for `storedImages`.
    private var storedBytes = 0
    /// How many bytes of images the terminal may keep before the renderer deletes the ones no cell shows, well
    /// under the quota past which a terminal evicts images itself, shown or not.
    var imageBudget = 32 << 20
    /// The frames that drew an image, which order the stored images by when one last drew them.
    private var frames = 0
    /// The shape the terminal last drew its cursor in.
    private var shape: Cursor.Shape?

    public init(colorDepth: ColorDepth = .truecolor, synchronizedOutput: Bool = true) {
        self.colorDepth = colorDepth
        self.synchronizedOutput = synchronizedOutput
    }

    public init(capabilities: Capabilities) {
        self.init(colorDepth: capabilities.colorDepth, synchronizedOutput: capabilities.synchronizedOutput)
    }

    /// Forgets what the terminal shows, so the next frame clears the screen and draws every cell, and sends again
    /// each image the frame draws. Call it, and draw every view again, after anything else may have written to the
    /// screen, such as a resume from the shell, which takes the alternate screen's images with it.
    public mutating func invalidate() {
        frontSize = nil
        for id in storedImages.keys { storedImages[id]!.isSent = false }
    }

    /// Appends the bytes that change what the terminal shows into `buffer`, or nothing if it already shows it.
    public mutating func render(_ buffer: Buffer, into output: inout [UInt8]) {
        let start = output.count
        let size = buffer.size
        if frontSize != size || self.buffer != ObjectIdentifier(buffer) {
            beginFrame(&output)
            // Erasing the screen leaves blank cells in the terminal's colors, so only the rest need drawing.
            output.append("\u{1b}[0m\u{1b}[2J\u{1b}[?25l")
            cursor = nil
            shape = nil
            pen = 0
            if link != nil { output.append("\u{1b}]8;;\u{1b}\\") }
            link = nil
            position = nil
            front = Array(repeating: .blank, count: buffer.cells.count)
            buffer.dirtyRows = Array(repeating: true, count: size.rows)
            frontSize = size
            self.buffer = ObjectIdentifier(buffer)
            sequences = []
        }
        let columns = size.columns
        if !buffer.images.isEmpty { sendImages(of: buffer, start: start, into: &output) }
        buffer.cells.withUnsafeBufferPointer { cells in
            for row in 0..<size.rows where buffer.dirtyRows[row] {
                buffer.dirtyRows[row] = false
                let base = row * columns
                var column = 0
                while column < columns {
                    let index = base + column
                    let cell = cells[index]
                    guard cell != front[index] else {
                        column += 1
                        continue
                    }
                    if output.count == start { beginFrame(&output) }
                    column += draw(cell, at: column, row: row, in: cells, of: buffer, into: &output)
                }
            }
        }
        // A link left open would take in whatever the terminal writes next, so each frame closes its last.
        if link != nil {
            output.append("\u{1b}]8;;\u{1b}\\")
            link = nil
            pen = nil
        }
        placeCursor(buffer.cursor, size: size, start: start, into: &output)
        if output.count > start, synchronizedOutput { output.append("\u{1b}[?2026l") }
        if buffer.compact(alongside: &front) {
            sequences = []
            pen = nil
        }
    }

    /// Sends each image the frame drew that the terminal doesn't have, before any of its placeholders. If that
    /// takes the terminal past the budget, it first deletes the images no cell shows, those drawn longest ago first,
    /// and sends any of them again on the frame that shows it.
    private mutating func sendImages(of buffer: Buffer, start: Int, into output: inout [UInt8]) {
        frames += 1
        var sending: [TerminalImage] = []
        var incoming = 0
        for image in buffer.images {
            if let stored = storedImages[image.id] {
                storedImages[image.id]!.lastDrawn = frames
                if !stored.isSent { sending.append(image) }
            } else {
                sending.append(image)
                incoming += image.storedBytes
            }
        }
        buffer.images.removeAll(keepingCapacity: true)
        guard !sending.isEmpty else { return }
        if output.count == start { beginFrame(&output) }
        if storedBytes + incoming > imageBudget {
            let kept = buffer.shownImages().union(sending.map(\.id))
            let unseen = storedImages.filter { !kept.contains($0.key) }.sorted { $0.value.lastDrawn < $1.value.lastDrawn }
            for (id, stored) in unseen where storedBytes + incoming > imageBudget {
                output.append(contentsOf: TerminalImage.deletion(of: id))
                storedImages[id] = nil
                storedBytes -= stored.bytes
            }
        }
        for image in sending {
            output.append(contentsOf: image.transmission)
            if storedImages[image.id] == nil { storedBytes += image.storedBytes }
            storedImages[image.id] = StoredImage(bytes: image.storedBytes, lastDrawn: frames, isSent: true)
        }
    }

    private mutating func beginFrame(_ output: inout [UInt8]) {
        if synchronizedOutput { output.append("\u{1b}[?2026h") }
        // Without synchronized output, the cursor would flicker across the screen as the frame draws.
        if cursor != nil, !synchronizedOutput {
            output.append("\u{1b}[?25l")
            cursor = nil
        }
    }

    /// Draws the cell at `column` that changed, and any run after it that's cheapest written together, and returns
    /// how many cells it covered.
    private mutating func draw(_ cell: Cell, at column: Int, row: Int, in cells: UnsafeBufferPointer<Cell>,
                               of buffer: Buffer, into output: inout [UInt8]) -> Int {
        let columns = buffer.size.columns
        let index = row * columns + column
        // A wide character's right half draws with its left.
        if cell.glyph == .continuation {
            front[index] = cell
            return 1
        }
        let style = buffer.styles[Int(cell.style)]
        if cell.glyph == .space, style.erases {
            var length = 1
            while column + length < columns, cells[index + length] == cell { length += 1 }
            let reachesEnd = column + length == columns
            if length >= 6 || reachesEnd && length >= 3 {
                move(to: Point(column: column, row: row), in: cells, columns: columns, into: &output)
                setPen(cell.style, of: buffer, into: &output)
                if reachesEnd {
                    output.append("\u{1b}[K")
                } else {
                    output.append("\u{1b}[")
                    output.append(decimal: length)
                    output.append("X")
                }
                for offset in 0..<length { front[index + offset] = cell }
                return length
            }
        }
        move(to: Point(column: column, row: row), in: cells, columns: columns, into: &output)
        setPen(cell.style, of: buffer, into: &output)
        writeGlyph(cell.glyph, of: buffer, into: &output)
        front[index] = cell
        let width = cell.glyph.isWide && column + 1 < columns ? 2 : 1
        if width == 2 { front[index + 1] = cells[index + 1] }
        let next = column + width
        // A character whose width terminals disagree on, or one at the right edge, leaves the cursor where it
        // can't be trusted.
        position = next >= columns || isUncertain(cell.glyph) ? nil : Point(column: next, row: row)
        return width
    }

    private func isUncertain(_ glyph: Glyph) -> Bool {
        glyph.isInterned || glyph.scalar >= 0x1_f000 || glyph.scalar >= 0x80 && ColumnWidth.isNarrowEmoji(glyph.scalar)
    }

    private func writeGlyph(_ glyph: Glyph, of buffer: Buffer, into output: inout [UInt8]) {
        if glyph.isInterned {
            output.append(contentsOf: buffer.graphemes[glyph.index].utf8)
        } else {
            output.append(scalar: glyph.scalar)
        }
    }

    /// Moves the terminal's cursor in the fewest bytes, rewriting a few unchanged cells where that's shorter than
    /// a move.
    private mutating func move(to target: Point, in cells: UnsafeBufferPointer<Cell>, columns: Int,
                               into output: inout [UInt8]) {
        if let position, position.row == target.row {
            if position.column == target.column { return }
            if target.column == 0 {
                output.append(13)
                self.position = target
                return
            }
            let gap = target.column - position.column
            if gap > 0 {
                if gap <= 3, let pen, link == nil {
                    let base = target.row * columns + position.column
                    // Each cell in the gap is unchanged, so writing it again changes nothing.
                    let rewritable = (0..<gap).allSatisfy { offset in
                        let cell = cells[base + offset]
                        return cell.style == pen && !cell.glyph.isWide && !cell.glyph.isInterned
                            && cell.glyph.scalar &- 0x20 < 0x5f
                    }
                    if rewritable {
                        for offset in 0..<gap { output.append(UInt8(truncatingIfNeeded: cells[base + offset].glyph.scalar)) }
                        self.position = target
                        return
                    }
                }
                output.append("\u{1b}[")
                if gap > 1 { output.append(decimal: gap) }
                output.append("C")
            } else {
                output.append("\u{1b}[")
                if gap < -1 { output.append(decimal: -gap) }
                output.append("D")
            }
            self.position = target
            return
        }
        if let position, target.column == 0, target.row == position.row + 1 {
            output.append(13)
            output.append(10)
            self.position = target
            return
        }
        output.append("\u{1b}[")
        if target.row > 0 || target.column > 0 { output.append(decimal: target.row + 1) }
        if target.column > 0 {
            output.append(";")
            output.append(decimal: target.column + 1)
        }
        output.append("H")
        position = target
    }

    private mutating func setPen(_ style: UInt32, of buffer: Buffer, into output: inout [UInt8]) {
        guard style != pen else { return }
        let index = Int(style)
        if index >= sequences.count { sequences.append(contentsOf: repeatElement(nil, count: index - sequences.count + 1)) }
        let resolved = buffer.styles[index]
        if sequences[index] == nil { sequences[index] = sequence(for: resolved) }
        output.append(contentsOf: sequences[index]!)
        pen = style
        if resolved.link != link {
            output.append("\u{1b}]8;;")
            if let target = resolved.link { output.append(sanitized: target) }
            output.append("\u{1b}\\")
            link = resolved.link
        }
    }

    /// The SGR sequence that sets every part of a style, from a reset.
    private func sequence(for style: Style) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.append("\u{1b}[0")
        let attributes = style.attributes
        if attributes.contains(.bold) { bytes.append(";1") }
        if attributes.contains(.dim) { bytes.append(";2") }
        if attributes.contains(.italic) { bytes.append(";3") }
        if attributes.contains(.underline) { bytes.append(";4") }
        if attributes.contains(.inverse) { bytes.append(";7") }
        if attributes.contains(.strikethrough) { bytes.append(";9") }
        appendColor(attributes.contains(.placeholder) ? style.foreground : style.foreground.reduced(to: colorDepth),
                    base: 30, into: &bytes)
        appendColor(style.background.reduced(to: colorDepth), base: 40, into: &bytes)
        bytes.append("m")
        return bytes
    }

    private func appendColor(_ color: Color, base: Int, into bytes: inout [UInt8]) {
        switch color {
        case .default:
            return
        case .palette(let index) where index < 8:
            bytes.append(";")
            bytes.append(decimal: base + Int(index))
        case .palette(let index) where index < 16:
            bytes.append(";")
            bytes.append(decimal: base + 60 + Int(index) - 8)
        case .palette(let index):
            bytes.append(";")
            bytes.append(decimal: base + 8)
            bytes.append(";5;")
            bytes.append(decimal: Int(index))
        case .rgb(let red, let green, let blue):
            bytes.append(";")
            bytes.append(decimal: base + 8)
            bytes.append(";2;")
            bytes.append(decimal: Int(red))
            bytes.append(";")
            bytes.append(decimal: Int(green))
            bytes.append(";")
            bytes.append(decimal: Int(blue))
        }
    }

    private mutating func placeCursor(_ target: Cursor?, size: Size, start: Int, into output: inout [UInt8]) {
        let target = target.flatMap { Rect(origin: .zero, size: size).contains($0.position) ? $0 : nil }
        guard let target else {
            if cursor != nil {
                if output.count == start { beginFrame(&output) }
                output.append("\u{1b}[?25l")
                cursor = nil
            }
            return
        }
        guard target != cursor || position != target.position else { return }
        if output.count == start { beginFrame(&output) }
        moveCursor(to: target.position, into: &output)
        if shape != target.shape {
            // DECSCUSR's steady shapes.
            let code = switch target.shape {
            case .block: 2
            case .underline: 4
            case .bar: 6
            }
            output.append("\u{1b}[")
            output.append(decimal: code)
            output.append(" q")
            shape = target.shape
        }
        if cursor == nil { output.append("\u{1b}[?25h") }
        cursor = target
    }

    /// Moves the cursor with an absolute position, since the cells around it are drawn.
    private mutating func moveCursor(to target: Point, into output: inout [UInt8]) {
        guard position != target else { return }
        output.append("\u{1b}[")
        output.append(decimal: target.row + 1)
        output.append(";")
        output.append(decimal: target.column + 1)
        output.append("H")
        position = target
    }
}

/// An image the terminal keeps.
private struct StoredImage {
    var bytes: Int
    var lastDrawn: Int
    /// Whether the terminal surely has it, which an invalidation leaves unknown until the image is sent again.
    var isSent: Bool
}
