/// How many columns text takes in a terminal, to Thrush's rules: xterm's Unicode 11 widths, with Unicode 18's wide
/// scalars in U+1F000 to U+1FFFF.
public enum ColumnWidth {
    /// The columns a scalar takes on its own.
    public static func of(_ scalar: Unicode.Scalar) -> Int {
        let width = entry(scalar.value)
        return width == 3 ? (isSkinTone(scalar.value) ? 2 : 1) : width
    }

    /// The columns a character takes, which a terminal prints as one cell or as the run of cells its scalars make.
    /// A zero-width scalar joins the character, and a variation selector 16 widens a narrow emoji. A regional
    /// indicator joins a lone one into a flag, a skin tone modifier joins an emoji, and an emoji joins an emoji that
    /// ends in a zero-width joiner. Each of those makes a character two columns wide. Any other scalar takes its own
    /// columns after the character's.
    public static func of(_ character: Character) -> Int {
        let scalars = character.unicodeScalars
        var iterator = scalars.makeIterator()
        guard let first = iterator.next() else { return 0 }
        // Most characters are one scalar, and most of those are ASCII.
        if first.value < 0x7f, first.value >= 0x20 {
            guard let second = iterator.next() else { return 1 }
            return width(of: first, then: second, rest: &iterator)
        }
        guard let second = iterator.next() else { return isControl(first.value) ? 0 : of(first) }
        return width(of: first, then: second, rest: &iterator)
    }

    /// The columns a string takes, the sum of its characters'.
    public static func of(_ text: some StringProtocol) -> Int {
        let utf8 = text.utf8
        return utf8.withContiguousStorageIfAvailable { bytes in
            // Printable ASCII is one column a byte, so it's measured without forming characters.
            var columns = 0, offset = 0
            while offset < bytes.count {
                if bytes.isLoneASCII(at: offset) {
                    columns += 1
                    offset += 1
                    continue
                }
                let index = utf8.index(utf8.startIndex, offsetBy: offset), next = text.index(after: index)
                columns += of(text[index])
                offset += utf8.distance(from: index, to: next)
            }
            return columns
        } ?? text.reduce(0) { $0 + of($1) }
    }

    private static func width(of first: Unicode.Scalar, then second: Unicode.Scalar,
                              rest: inout String.UnicodeScalarView.Iterator) -> Int {
        if isControl(first.value) { return 0 }
        // A cluster opens with its first scalar's cell, and each scalar after it joins that cell or opens another.
        var start = first.value
        var cellWidth = of(first)
        var total = 0
        var count = 1
        var endsWithJoiner = false
        var next: Unicode.Scalar? = second
        while let scalar = next {
            let value = scalar.value
            let columns = of(scalar)
            if let joined = width(joining: value, width: columns, start: start, cellWidth: cellWidth,
                                  count: count, endsWithJoiner: endsWithJoiner) {
                cellWidth = joined
                count += 1
            } else {
                total += cellWidth
                start = value
                cellWidth = columns
                count = 1
            }
            endsWithJoiner = value == 0x200d
            next = rest.next()
        }
        return min(total + cellWidth, 2)
    }

    /// The width of a cell that opened with `start` once `scalar` joins it, or nil when `scalar` opens a cell of its
    /// own, as Thrush decides.
    private static func width(joining scalar: UInt32, width: Int, start: UInt32, cellWidth: Int, count: Int,
                              endsWithJoiner: Bool) -> Int? {
        if width == 0 {
            return scalar == 0xfe0f && cellWidth == 1 && isNarrowEmoji(start) ? 2 : cellWidth
        }
        if isRegionalIndicator(scalar) {
            return isRegionalIndicator(start) && count == 1 ? 2 : nil
        }
        guard isEmoji(start) else { return nil }
        if isSkinTone(scalar) { return endsWithJoiner ? nil : 2 }
        guard isEmoji(scalar) else { return nil }
        return endsWithJoiner ? max(cellWidth, width) : nil
    }

    /// A C0 or C1 control, or delete, which a buffer never prints.
    static func isControl(_ scalar: UInt32) -> Bool {
        scalar < 0x20 || scalar &- 0x7f < 0x21
    }

    /// A narrow emoji, such as ❤, © or the keycap base 1, takes one column on its own and two once a variation
    /// selector 16 asks for its emoji presentation.
    static func isNarrowEmoji(_ scalar: UInt32) -> Bool {
        entry(scalar) == 3 && !isRegionalIndicator(scalar) && !isSkinTone(scalar)
    }

    /// An emoji that can begin or continue a zero-width joiner sequence: a narrow emoji, or a wide character among
    /// the arrows, symbols and pictographs, apart from regional indicators and skin tone modifiers.
    static func isEmoji(_ scalar: UInt32) -> Bool {
        guard scalar >= 0x80, !isRegionalIndicator(scalar), !isSkinTone(scalar) else { return false }
        let width = entry(scalar)
        return width == 3 || width == 2 && (scalar &- 0x2190 < 0xa70 || scalar &- 0x1_f000 < 0x1000)
    }

    /// One of the 26 letters that pair into a flag.
    static func isRegionalIndicator(_ scalar: UInt32) -> Bool { scalar &- 0x1_f1e6 < 26 }

    /// One of the five skin tone modifiers.
    static func isSkinTone(_ scalar: UInt32) -> Bool { scalar &- 0x1_f3fb < 5 }

    /// The table's two bits for a scalar: its width, or 3 for a narrow emoji, a regional indicator or a skin tone
    /// modifier, whose width depends on its neighbors. Each page holds eight words of 32 two-bit entries.
    private static func entry(_ scalar: UInt32) -> Int {
        let code = Int(scalar)
        let page = Int(pageIndices[code >> 8])
        let word = widthWords[page * 8 + (code & 255) / 32]
        return Int((word >> ((code & 31) * 2)) & 3)
    }
}

extension UnsafeBufferPointer<UInt8> {
    /// Whether the UTF-8 byte at `offset` is printable ASCII that's a character of its own, one column wide. One
    /// followed by a non-ASCII byte may begin a longer character, as `e` and a combining accent do.
    func isLoneASCII(at offset: Int) -> Bool {
        self[offset] &- 0x20 < 0x5f && (offset + 1 == count || self[offset + 1] < 0x80)
    }
}
