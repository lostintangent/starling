extension StringProtocol {
    /// The lines this text takes at `width` columns. A line breaks at the spaces before the word that would cross
    /// the width, which no line keeps, and within a word only when the word alone is wider than a line. A newline
    /// always ends a line.
    public func wrapped(toWidth width: Int) -> [SubSequence] {
        guard width > 0 else { return [self[...]] }
        var lines: [SubSequence] = []
        var lineStart = startIndex
        var column = 0
        // The last run of spaces on this line: where a line broken there ends and the next begins, and the column
        // where the next begins.
        var spacesStart: Index?
        var afterSpaces = startIndex
        var columnAfterSpaces = 0
        var index = startIndex
        while index < endIndex {
            let character = self[index]
            let next = self.index(after: index)
            if character.isNewline {
                lines.append(self[lineStart..<(spacesStart.flatMap { afterSpaces == index ? $0 : nil } ?? index)])
                lineStart = next
                column = 0
                spacesStart = nil
                index = next
                continue
            }
            let characterWidth = ColumnWidth.of(character)
            if character == " " {
                if spacesStart == nil || afterSpaces != index { spacesStart = index }
                column += characterWidth
                afterSpaces = next
                columnAfterSpaces = column
                index = next
                continue
            }
            if column + characterWidth > width, column > 0 {
                if let end = spacesStart, end > lineStart {
                    lines.append(self[lineStart..<end])
                    lineStart = afterSpaces
                    column -= columnAfterSpaces
                } else {
                    lines.append(self[lineStart..<index])
                    lineStart = index
                    column = 0
                }
                spacesStart = nil
                // The character may still not fit on the new line, so it's measured again.
                continue
            }
            column += characterWidth
            index = next
        }
        lines.append(self[lineStart..<endIndex])
        return lines
    }
}
