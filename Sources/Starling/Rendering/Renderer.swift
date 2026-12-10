import Darwin

/// Turns a buffer into the bytes that make a terminal show it. It keeps the cells the terminal shows, and each frame
/// writes only the cells that changed, in as few bytes as it can, inside synchronized output where the terminal
/// has it.
package struct Renderer {
    /// What the terminal does, which decides how each frame is written: its colors, synchronized output, margins,
    /// images, progress and notifications.
    package let capabilities: Capabilities
    /// Whether images draw with iTerm2's inline images, over their placeholders' cells, rather than with the
    /// placeholder characters kitty's graphics protocol draws.
    private var inlineImages: Bool { capabilities.inlineImages && !capabilities.kittyGraphics }
    /// Whether kitty graphics commands go to the terminal outside tmux through tmux's passthrough.
    private var tmuxPassthrough: Bool { capabilities.tmux?.passesThrough ?? false }
    /// Counts the notifications posted, for OSC 99's identifiers.
    private var notificationCount = 0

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
    /// Whether the terminal's cursor, always a bar, last blinked.
    private var blinks: Bool?
    /// The title the terminal shows, or nil for its own, and whether it shows progress.
    private var title: String?
    private var showsProgress = false
    /// The shape the terminal shows the pointer in, or nil for its own.
    private var pointerStyle: PointerStyle?

    package init(capabilities: Capabilities) {
        self.capabilities = capabilities
    }

    /// Forgets what the terminal shows, so the next frame clears the screen and draws every cell, and sends again
    /// each image the frame draws. Call it, and draw every view again, after anything else may have written to the
    /// screen, such as a resume from the shell, which takes the alternate screen's images with it.
    package mutating func invalidate() {
        frontSize = nil
        // Leaving puts back the terminal's own title and clears its progress.
        title = nil
        showsProgress = false
        pointerStyle = nil
        for id in storedImages.keys { storedImages[id]!.isSent = false }
    }

    /// Appends the bytes that change what the terminal shows into `buffer`, or nothing if it already shows it.
    package mutating func render(_ buffer: Buffer, into output: inout [UInt8]) {
        let start = output.count
        let size = buffer.size
        let isWhole = frontSize != size || self.buffer != ObjectIdentifier(buffer)
        if isWhole {
            beginFrame(&output)
            // Erasing the screen leaves blank cells in the terminal's colors, so only the rest need drawing.
            output.append("\u{1b}[0m\u{1b}[2J\u{1b}[?25l")
            cursor = nil
            blinks = nil
            pen = 0
            if link != nil { output.append("\u{1b}]8;;\u{1b}\\") }
            link = nil
            position = nil
            front = Array(repeating: .blank, count: buffer.cells.count)
            buffer.dirtyRows = Array(repeating: true, count: size.rows)
            frontSize = size
            // Each style's sequence holds as long as the buffer that numbered it does.
            if self.buffer != ObjectIdentifier(buffer) { sequences = [] }
            self.buffer = ObjectIdentifier(buffer)
        }
        let columns = size.columns
        // Only an image's own drawing puts its placeholders in cells, so a frame that drew none changed none.
        if !buffer.images.isEmpty {
            if inlineImages {
                drawInlineImages(of: buffer, start: start, into: &output)
            } else {
                sendImages(of: buffer, start: start, into: &output)
            }
        }
        if !isWhole, !inlineImages { scrollMovedRows(of: buffer, start: start, into: &output) }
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
        if output.count > start, capabilities.synchronizedOutput { output.append("\u{1b}[?2026l") }
        writeTitleAndProgress(of: buffer, into: &output)
        writePointerStyle(of: buffer, into: &output)
        postNotifications(of: buffer, into: &output)
        if buffer.compact(alongside: &front) {
            sequences = []
            pen = nil
        }
    }

    /// Appends only what the terminal shows beside the buffer's cells, its title, progress and notifications, for a
    /// test terminal that takes the cells straight from the buffer.
    package mutating func renderTerminalState(of buffer: Buffer, into output: inout [UInt8]) {
        writeTitleAndProgress(of: buffer, into: &output)
        writePointerStyle(of: buffer, into: &output)
        postNotifications(of: buffer, into: &output)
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
                output.append(contentsOf: TerminalImage.deletion(of: id, throughTmux: tmuxPassthrough))
                storedImages[id] = nil
                storedBytes -= stored.bytes
            }
        }
        for image in sending {
            output.append(contentsOf: image.transmission(throughTmux: tmuxPassthrough))
            if storedImages[image.id] == nil { storedBytes += image.storedBytes }
            storedImages[image.id] = StoredImage(bytes: image.storedBytes, lastDrawn: frames, isSent: true)
        }
    }

    /// Draws each image whose placeholder cells changed as an inline image over the part of it that cells show, at
    /// that part's top left, and never writes the placeholder characters themselves. The cells within that part
    /// that show something else are written again after it, and another image among them is drawn again too.
    private mutating func drawInlineImages(of buffer: Buffer, start: Int, into output: inout [UInt8]) {
        var drawn: [UInt32: TerminalImage] = [:]
        for image in buffer.images { drawn[image.id] = image }
        buffer.images.removeAll(keepingCapacity: true)
        let ids = buffer.imageIDs()
        let size = buffer.size
        let columns = size.columns
        buffer.cells.withUnsafeBufferPointer { cells in
            // Each image to draw, by its id and where its top left falls, which may be off the screen.
            var pending: [Placement] = []
            var placed: Set<Placement> = []
            var changed: [Int] = []
            func placement(at index: Int) -> Placement? {
                let cell = cells[index]
                guard let id = ids[Int(cell.style)], let position = buffer.placeholderPosition(of: cell) else { return nil }
                return Placement(id: id, origin: Point(column: index % columns - position.column,
                                                       row: index / columns - position.row))
            }
            for row in 0..<size.rows where buffer.dirtyRows[row] {
                for index in row * columns..<(row + 1) * columns where cells[index] != front[index] {
                    guard let found = placement(at: index) else { continue }
                    changed.append(index)
                    if placed.insert(found).inserted { pending.append(found) }
                }
            }
            var next = 0
            while next < pending.count {
                let placing = pending[next]
                next += 1
                guard let image = drawn[placing.id] else { continue }
                let origin = placing.origin
                // The part of the image its own cells show.
                var part: Rect?
                let bounds = Rect(origin: origin, size: image.size).intersection(buffer.bounds)
                for row in bounds.minRow..<max(bounds.minRow, bounds.maxRow) {
                    for column in bounds.minColumn..<bounds.maxColumn {
                        guard placement(at: row * columns + column) == placing else { continue }
                        let cell = Rect(column: column, row: row, columns: 1, rows: 1)
                        part = part?.union(cell) ?? cell
                    }
                }
                guard let part, let bytes = image.inlineImage(showing: Rect(
                    column: part.minColumn - origin.column, row: part.minRow - origin.row,
                    columns: part.size.columns, rows: part.size.rows))
                else { continue }
                if output.count == start { beginFrame(&output) }
                move(to: part.origin, in: cells, columns: columns, into: &output)
                setPen(cells[part.minRow * columns + part.minColumn].style, of: buffer, into: &output)
                output.append(contentsOf: bytes)
                position = nil
                for row in part.minRow..<part.maxRow {
                    for column in part.minColumn..<part.maxColumn {
                        let index = row * columns + column
                        if let shown = placement(at: index) {
                            if shown == placing {
                                front[index] = cells[index]
                            } else if placed.insert(shown).inserted {
                                pending.append(shown)
                            }
                        } else {
                            front[index] = Cell(glyph: .unknown, style: 0)
                            buffer.dirtyRows[row] = true
                        }
                    }
                }
            }
            for index in changed { front[index] = cells[index] }
        }
    }

    /// Finds a band of rows that moved up or down together since the last frame, as a transcript following its newest
    /// message does, and scrolls the terminal's copy of it, so the frame writes only the rows that came into view. The
    /// band spans the screen's width, or the columns that changed where the terminal takes left and right margins,
    /// and it scrolls only when that writes fewer cells than drawing it again. Inline images might not move with
    /// their cells, so they never scroll.
    private mutating func scrollMovedRows(of buffer: Buffer, start: Int, into output: inout [UInt8]) {
        let size = buffer.size, columns = size.columns
        guard size.rows >= 3, columns > 0 else { return }
        var top = -1, bottom = -1, left = columns, right = -1, changed = 0
        buffer.cells.withUnsafeBufferPointer { cells in
            for row in 0..<size.rows where buffer.dirtyRows[row] {
                let base = row * columns
                var first = 0
                while first < columns, cells[base + first] == front[base + first] { first += 1 }
                guard first < columns else { continue }
                var last = columns - 1
                while cells[base + last] == front[base + last] { last -= 1 }
                if top < 0 { top = row }
                bottom = row
                left = min(left, first)
                right = max(right, last)
                changed += 1
            }
        }
        guard changed >= 3 else { return }
        if !capabilities.leftRightMargins { (left, right) = (0, columns - 1) }
        let shift: Int, band: ClosedRange<Int>
        let found: (shift: Int, band: ClosedRange<Int>)? = buffer.cells.withUnsafeBufferPointer { cells in
            front.withUnsafeBufferPointer { front in
                // FNV-1a over each cell as one number, which is quick, and a collision only costs a check.
                func hash(_ cells: UnsafeBufferPointer<Cell>, _ row: Int) -> UInt64 {
                    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
                    for index in (row * columns + left)...(row * columns + right) {
                        let cell = cells[index]
                        hash = (hash ^ (UInt64(cell.glyph.rawValue) << 32 | UInt64(cell.style))) &* 0x100_0000_01b3
                    }
                    return hash
                }
                // A cell is two plain numbers, so rows compare as bytes.
                func matches(_ row: Int, _ source: Int) -> Bool {
                    memcmp(cells.baseAddress! + row * columns + left, front.baseAddress! + source * columns + left,
                           (right - left + 1) * MemoryLayout<Cell>.stride) == 0
                }
                // Each row the terminal shows, by what it shows, where only one row shows that, as a line moved
                // from one place to another is.
                var shown: [UInt64: Int?] = [:]
                shown.reserveCapacity(size.rows)
                for row in 0..<size.rows {
                    let key = hash(front, row)
                    shown[key] = shown[key] == nil ? .some(row) : .some(nil)
                }
                var votes: [Int: Int] = [:]
                votes.reserveCapacity(bottom - top + 1)
                for row in top...bottom {
                    if let source = shown[hash(cells, row)] ?? nil, source != row { votes[source - row, default: 0] += 1 }
                }
                guard let shift = votes.max(by: { ($0.value, -abs($0.key)) < ($1.value, -abs($1.key)) })?.key
                else { return nil }
                // The longest run of rows that each show what the terminal shows `shift` rows away.
                var best: ClosedRange<Int>?, run: Int?
                for row in max(0, -shift)..<min(size.rows, size.rows - shift) {
                    if matches(row, row + shift) {
                        let first = run ?? row
                        run = first
                        if row - first + 1 > best.map({ $0.count }) ?? 0 { best = first...row }
                    } else {
                        run = nil
                    }
                }
                guard let best, best.count >= 2 else { return nil }
                return (shift, best)
            }
        }
        guard let found else { return }
        (shift, band) = found
        // What scrolls: the band and the rows the band moves through, which the scroll leaves blank.
        let rows = shift > 0 ? band.lowerBound...(band.upperBound + shift) : (band.lowerBound + shift)...band.upperBound
        let isNarrow = left > 0 || right < columns - 1
        // The cells that differ from what the terminal shows, before the scroll and after it.
        let cost: (before: Int, after: Int) = buffer.cells.withUnsafeBufferPointer { cells in
            front.withUnsafeBufferPointer { front in
                func splits(_ index: Int) -> Bool { cells[index].glyph == .continuation || front[index].glyph == .continuation }
                var (before, after) = (0, 0)
                for row in rows {
                    let base = row * columns
                    // A wide character across a margin would be split by the scroll.
                    if left > 0 && splits(base + left) || right + 1 < columns && splits(base + right + 1) {
                        return (before, .max)
                    }
                    // A row of the band shows after the scroll just what it should.
                    let source = band.contains(row) ? nil : rows.contains(row + shift) ? (row + shift) * columns : -1
                    for column in left...right {
                        let cell = cells[base + column]
                        if cell != front[base + column] { before += 1 }
                        if let source, cell != (source < 0 ? .blank : front[source + column]) { after += 1 }
                    }
                }
                return (before, after)
            }
        }
        // Setting the margins and scrolling costs about as much as writing a dozen cells.
        guard cost.after < cost.before - 12 else { return }
        if output.count == start { beginFrame(&output) }
        // The rows a scroll leaves are blank in the pen's background, so the pen goes back to the terminal's own.
        output.append("\u{1b}[0m")
        pen = 0
        if isNarrow {
            output.append("\u{1b}[?69h\u{1b}[")
            output.append(decimal: left + 1)
            output.append(";")
            output.append(decimal: right + 1)
            output.append("s")
        }
        output.append("\u{1b}[")
        output.append(decimal: rows.lowerBound + 1)
        output.append(";")
        output.append(decimal: rows.upperBound + 1)
        output.append("r")
        // A line feed at the bottom margin scrolls up, and a reverse index at the top margin scrolls down, as every
        // terminal since the VT100 does.
        output.append("\u{1b}[")
        output.append(decimal: (shift > 0 ? rows.upperBound : rows.lowerBound) + 1)
        output.append(";")
        output.append(decimal: left + 1)
        output.append("H")
        for _ in 0..<abs(shift) { output.append(shift > 0 ? "\n" : "\u{1b}M") }
        output.append("\u{1b}[r")
        if isNarrow { output.append("\u{1b}[s\u{1b}[?69l") }
        // Setting margins puts the cursor at the top left.
        position = nil
        // The terminal's copy moves as its screen did, each row taken before it's overwritten.
        func move(_ row: Int) {
            let count = right - left + 1
            front.withUnsafeMutableBufferPointer { front in
                let target = front.baseAddress! + row * columns + left
                if rows.contains(row + shift) {
                    target.update(from: front.baseAddress! + (row + shift) * columns + left, count: count)
                } else {
                    target.update(repeating: .blank, count: count)
                }
            }
            buffer.dirtyRows[row] = true
        }
        if shift > 0 { for row in rows { move(row) } } else { for row in rows.reversed() { move(row) } }
    }

    /// Tells the terminal the pointer's shape, when it changed and the terminal draws it.
    private mutating func writePointerStyle(of buffer: Buffer, into output: inout [UInt8]) {
        guard let names = capabilities.pointerShapeNames, buffer.pointerStyle != pointerStyle else { return }
        pointerStyle = buffer.pointerStyle
        output.append(contentsOf: PointerStyle.sequence(pointerStyle, in: names).utf8)
    }

    /// Tells the terminal the buffer's title and progress, when they changed. A title that goes puts back the
    /// terminal's own, which taking the terminal over saved.
    private mutating func writeTitleAndProgress(of buffer: Buffer, into output: inout [UInt8]) {
        if buffer.title != title {
            title = buffer.title
            if let title {
                output.append("\u{1b}]2;")
                output.append(contentsOf: title.sanitized.utf8)
                output.append("\u{1b}\\")
            } else {
                output.append("\u{1b}[23;0t\u{1b}[22;0t")
            }
        }
        if capabilities.progressReports, buffer.showsProgress != showsProgress {
            showsProgress = buffer.showsProgress
            output.append(showsProgress ? "\u{1b}]9;4;3\u{1b}\\" : "\u{1b}]9;4;0\u{1b}\\")
        }
    }

    /// Posts the notifications the frame brought, in the terminal's protocol, sanitized and at most 1,000 characters
    /// each, since their words come from a server.
    private mutating func postNotifications(of buffer: Buffer, into output: inout [UInt8]) {
        defer { buffer.notifications.removeAll() }
        guard let notifications = capabilities.notifications else { return }
        func clean(_ text: String) -> String { String(text.sanitized.prefix(1000)) }
        for notification in buffer.notifications {
            let title = clean(notification.title), body = clean(notification.body)
            var command: [UInt8] = []
            switch notifications {
            case .osc9:
                // A line starting with a number could read as another OSC 9 command, such as 4 for progress.
                let line = "\(title): \(body)"
                command.append("\u{1b}]9;")
                command.append(contentsOf: (line.first?.isNumber ?? false ? " " + line : line).utf8)
                command.append("\u{1b}\\")
            case .osc777:
                // The title ends at its first semicolon, so it has none.
                command.append("\u{1b}]777;notify;")
                command.append(contentsOf: String(title.map { $0 == ";" ? "," : $0 }).utf8)
                command.append(";")
                command.append(contentsOf: body.utf8)
                command.append("\u{1b}\\")
            case .osc99:
                notificationCount += 1
                command.append("\u{1b}]99;i=")
                command.append(decimal: notificationCount)
                command.append(":d=0:e=1;")
                command.append(base64: title.utf8)
                command.append("\u{1b}\\\u{1b}]99;i=")
                command.append(decimal: notificationCount)
                command.append(":p=body:e=1;")
                command.append(base64: body.utf8)
                command.append("\u{1b}\\")
            }
            output.append(contentsOf: tmuxPassthrough ? TmuxClient.passthrough(command) : command)
        }
    }

    private mutating func beginFrame(_ output: inout [UInt8]) {
        if capabilities.synchronizedOutput { output.append("\u{1b}[?2026h") }
        // Without synchronized output, the cursor would flicker across the screen as the frame draws.
        if cursor != nil, !capabilities.synchronizedOutput {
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
        if cell.glyph == .space, buffer.styles[Int(cell.style)].erases {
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
        appendColor(attributes.contains(.placeholder) ? style.foreground : style.foreground.reduced(to: capabilities.colorDepth),
                    base: 30, into: &bytes)
        appendColor(style.background.reduced(to: capabilities.colorDepth), base: 40, into: &bytes)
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
        if blinks != target.blinks {
            // DECSCUSR's bar, blinking or steady.
            output.append(target.blinks ? "\u{1b}[5 q" : "\u{1b}[6 q")
            blinks = target.blinks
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

/// An image placed by its placeholders: its id, and where its top left falls.
private struct Placement: Hashable {
    var id: UInt32
    var origin: Point
}
