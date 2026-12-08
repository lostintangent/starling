import Starling

extension TestTerminal {
    /// What the terminal shows as SVG, in real colors: the terminal's own ink and fill where a cell uses them, and
    /// xterm's palette for the 256 colors. Each character sits at its cell, so widths show as a terminal draws them.
    public func svg(foreground: Color? = nil, background: Color? = nil, colorScheme: ColorScheme = .dark) -> String {
        let cellWidth = 9, cellHeight = 18
        let ink = Self.rgb(foreground) ?? (colorScheme == .dark ? (0xf2, 0xf2, 0xf2) : (0x1d, 0x1d, 0x1f))
        let paper = Self.rgb(background) ?? (colorScheme == .dark ? (0x1e, 0x1e, 0x1e) : (0xff, 0xff, 0xff))
        func resolve(_ style: Style) -> (ink: (Int, Int, Int), fill: (Int, Int, Int)) {
            var front = Self.rgb(style.foreground) ?? ink
            var back = Self.rgb(style.background) ?? paper
            if style.attributes.contains(.inverse) { swap(&front, &back) }
            if style.attributes.contains(.dim) {
                front = ((front.0 + back.0) / 2, (front.1 + back.1) / 2, (front.2 + back.2) / 2)
            }
            return (front, back)
        }
        func hex(_ color: (Int, Int, Int)) -> String {
            "#" + [color.0, color.1, color.2].map { String($0, radix: 16).leftPadded(to: 2) }.joined()
        }
        let width = size.columns * cellWidth, height = size.rows * cellHeight
        var svg = """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(width) \(height)" width="\(width)" height="\(height)">
            <rect id="terminal" width="\(width)" height="\(height)" fill="\(hex(paper))"/>
            <g font-family="SF Mono, Menlo, monospace" font-size="15" xml:space="preserve">

            """
        for row in 0..<size.rows {
            let y = row * cellHeight
            var column = 0
            while column < size.columns {
                let point = Point(column: column, row: row)
                let style = style(at: point)
                let (front, back) = resolve(style)
                // A run of cells in one style draws as one rectangle and one text, each character at its cell.
                var end = column + 1
                while end < size.columns, self.style(at: Point(column: end, row: row)) == style { end += 1 }
                if back != paper {
                    svg += "<rect x=\"\(column * cellWidth)\" y=\"\(y)\" width=\"\((end - column) * cellWidth)\" height=\"\(cellHeight)\" fill=\"\(hex(back))\"/>\n"
                }
                var characters = "", positions: [String] = []
                for cell in column..<end {
                    guard let character = character(at: Point(column: cell, row: row)), character != " " else { continue }
                    // Blocks and box drawing are shapes, as Ghostty and iTerm2 draw them, not a font's glyphs.
                    if let shape = Self.shape(for: character, x: cell * cellWidth, y: y, width: cellWidth,
                                              height: cellHeight, color: hex(front)) {
                        svg += shape
                        continue
                    }
                    characters += String(character).xmlEscaped
                    positions.append(String(cell * cellWidth))
                    // A character of several scalars still takes one position.
                    for _ in String(character).unicodeScalars.dropFirst() { positions.append(String(cell * cellWidth)) }
                }
                if !characters.isEmpty {
                    var attributes = "fill=\"\(hex(front))\""
                    if style.attributes.contains(.bold) { attributes += " font-weight=\"bold\"" }
                    if style.attributes.contains(.italic) { attributes += " font-style=\"italic\"" }
                    let decorations = [style.attributes.contains(.underline) ? "underline" : nil,
                                       style.attributes.contains(.strikethrough) ? "line-through" : nil].compactMap { $0 }
                    if !decorations.isEmpty { attributes += " text-decoration=\"\(decorations.joined(separator: " "))\"" }
                    svg += "<text x=\"\(positions.joined(separator: " "))\" y=\"\(y + 14)\" \(attributes)>\(characters)</text>\n"
                }
                column = end
            }
        }
        return svg + "</g>\n</svg>\n"
    }

    /// A block element as the rectangle it fills, or a light box-drawing line as strokes through the cell's middle,
    /// or nil for any other character.
    private static func shape(for character: Character, x: Int, y: Int, width: Int, height: Int, color: String) -> String? {
        guard let scalar = character.unicodeScalars.first?.value, character.unicodeScalars.count == 1 else { return nil }
        let w = Double(width), h = Double(height), left = Double(x), top = Double(y)
        func rect(_ dx: Double, _ dy: Double, _ rw: Double, _ rh: Double, opacity: Double = 1) -> String {
            "<rect x=\"\(left + dx)\" y=\"\(top + dy)\" width=\"\(rw)\" height=\"\(rh)\" fill=\"\(color)\""
                + (opacity < 1 ? " fill-opacity=\"\(opacity)\"" : "") + "/>\n"
        }
        switch scalar {
        case 0x2580: return rect(0, 0, w, h / 2)
        case 0x2581...0x2588:
            let fraction = Double(scalar - 0x2580) / 8
            return rect(0, h * (1 - fraction), w, h * fraction)
        case 0x2589...0x258f:
            let fraction = Double(0x2590 - scalar) / 8
            return rect(0, 0, w * fraction, h)
        case 0x2590: return rect(w / 2, 0, w / 2, h)
        case 0x2591, 0x2592, 0x2593: return rect(0, 0, w, h, opacity: Double(scalar - 0x2590) / 4)
        case 0x2594: return rect(0, 0, w, h / 8)
        case 0x2595: return rect(w * 7 / 8, 0, w / 8, h)
        default: break
        }
        // Light lines: which of the four arms from the cell's middle each draws, and whether its corner is round.
        let arms: (up: Bool, right: Bool, down: Bool, left: Bool, round: Bool)
        switch scalar {
        case 0x2500: arms = (false, true, false, true, false)
        case 0x2502: arms = (true, false, true, false, false)
        case 0x250c: arms = (false, true, true, false, false)
        case 0x2510: arms = (false, false, true, true, false)
        case 0x2514: arms = (true, true, false, false, false)
        case 0x2518: arms = (true, false, false, true, false)
        case 0x251c: arms = (true, true, true, false, false)
        case 0x2524: arms = (true, false, true, true, false)
        case 0x252c: arms = (false, true, true, true, false)
        case 0x2534: arms = (true, true, false, true, false)
        case 0x253c: arms = (true, true, true, true, false)
        case 0x256d: arms = (false, true, true, false, true)
        case 0x256e: arms = (false, false, true, true, true)
        case 0x256f: arms = (true, false, false, true, true)
        case 0x2570: arms = (true, true, false, false, true)
        default: return nil
        }
        let cx = left + w / 2, cy = top + h / 2
        var path = ""
        if arms.round {
            // A rounded corner curves from one arm's end through the middle to the other's.
            let start = arms.up ? "\(cx),\(top)" : "\(cx),\(top + h)"
            let end = arms.right ? "\(left + w),\(cy)" : "\(left),\(cy)"
            path = "M\(start) Q\(cx),\(cy) \(end)"
        } else {
            if arms.up { path += "M\(cx),\(top) L\(cx),\(cy) " }
            if arms.down { path += "M\(cx),\(cy) L\(cx),\(top + h) " }
            if arms.left { path += "M\(left),\(cy) L\(cx),\(cy) " }
            if arms.right { path += "M\(cx),\(cy) L\(left + w),\(cy) " }
        }
        return "<path d=\"\(path)\" stroke=\"\(color)\" stroke-width=\"1\" fill=\"none\"/>\n"
    }

    private static func rgb(_ color: Color?) -> (Int, Int, Int)? {
        switch color {
        case .rgb(let red, let green, let blue): (Int(red), Int(green), Int(blue))
        case .palette(let index): palette(index)
        case .default, nil: nil
        }
    }

    /// xterm's palette: the 16 ANSI colors, the 6×6×6 cube and the grays.
    private static func palette(_ index: UInt8) -> (Int, Int, Int) {
        let ansi: [(Int, Int, Int)] = [
            (0, 0, 0), (205, 0, 0), (0, 205, 0), (205, 205, 0), (0, 0, 238), (205, 0, 205), (0, 205, 205),
            (229, 229, 229), (127, 127, 127), (255, 0, 0), (0, 255, 0), (255, 255, 0), (92, 92, 255), (255, 0, 255),
            (0, 255, 255), (255, 255, 255),
        ]
        let index = Int(index)
        if index < 16 { return ansi[index] }
        if index >= 232 { return (8 + (index - 232) * 10, 8 + (index - 232) * 10, 8 + (index - 232) * 10) }
        let levels = [0, 95, 135, 175, 215, 255], cube = index - 16
        return (levels[cube / 36], levels[cube / 6 % 6], levels[cube % 6])
    }
}

extension String {
    fileprivate func leftPadded(to length: Int) -> String {
        String(repeating: "0", count: max(0, length - count)) + self
    }

    fileprivate var xmlEscaped: String {
        var escaped = ""
        for character in self {
            switch character {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            default: escaped.append(character)
            }
        }
        return escaped
    }
}
