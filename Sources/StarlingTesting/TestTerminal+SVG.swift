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
