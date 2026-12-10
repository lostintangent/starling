extension StringProtocol {
    /// The lines this text takes at `width` columns. A line breaks at the spaces before the word that would cross
    /// the width, which no line keeps, and within a word only when the word alone is wider than a line. A newline
    /// always ends a line.
    public func wrapped(toWidth width: Int) -> [SubSequence] {
        guard width > 0 else { return [self[...]] }
        let lines = utf8.withContiguousStorageIfAvailable { lines(toWidth: width, utf8: $0) }
            ?? Array(utf8).withUnsafeBufferPointer { lines(toWidth: width, utf8: $0) }
        return lines.map { self[utf8.index(startIndex, offsetBy: $0.lowerBound)..<utf8.index(startIndex, offsetBy: $0.upperBound)] }
    }

    /// The lines at `width` as ranges of the text's UTF-8, `bytes`. Printable ASCII is read from the bytes without
    /// forming characters.
    private func lines(toWidth width: Int, utf8 bytes: UnsafeBufferPointer<UInt8>) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var lineStart = 0
        var column = 0
        // The last run of spaces on this line: where a line broken there ends and the next begins, and the column
        // where the next begins.
        var spacesStart: Int?
        var afterSpaces = 0
        var columnAfterSpaces = 0
        var offset = 0
        while offset < bytes.count {
            let next: Int, characterWidth: Int, isNewline: Bool, isSpace: Bool
            if bytes.isLoneASCII(at: offset) {
                (next, characterWidth, isNewline, isSpace) = (offset + 1, 1, false, bytes[offset] == 0x20)
            } else {
                let index = utf8.index(startIndex, offsetBy: offset), after = self.index(after: index)
                let character = self[index]
                next = offset + utf8.distance(from: index, to: after)
                (characterWidth, isNewline, isSpace) = (ColumnWidth.of(character), character.isNewline, character == " ")
            }
            if isNewline {
                lines.append(lineStart..<(spacesStart.flatMap { afterSpaces == offset ? $0 : nil } ?? offset))
                lineStart = next
                column = 0
                spacesStart = nil
                offset = next
                continue
            }
            if isSpace {
                if spacesStart == nil || afterSpaces != offset { spacesStart = offset }
                column += characterWidth
                afterSpaces = next
                columnAfterSpaces = column
                offset = next
                continue
            }
            if column + characterWidth > width, column > 0 {
                if let end = spacesStart, end > lineStart {
                    lines.append(lineStart..<end)
                    lineStart = afterSpaces
                    column -= columnAfterSpaces
                } else {
                    lines.append(lineStart..<offset)
                    lineStart = offset
                    column = 0
                }
                spacesStart = nil
                // The character may still not fit on the new line, so it's measured again.
                continue
            }
            column += characterWidth
            offset = next
        }
        lines.append(lineStart..<bytes.count)
        return lines
    }
}
