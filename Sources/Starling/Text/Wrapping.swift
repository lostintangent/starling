extension StringProtocol {
    /// The lines this text takes at `width` columns. A line breaks at the spaces before the word that would cross
    /// the width, which no line keeps, and within a word only when the word alone is wider than a line. A newline
    /// always ends a line.
    public func wrapped(toWidth width: Int) -> [SubSequence] {
        guard width > 0 else { return [self[...]] }
        return readingCharacters { reader in
            var lines: [SubSequence] = []
            func line(_ start: Int, _ end: Int) -> SubSequence {
                self[utf8.index(startIndex, offsetBy: start)..<utf8.index(startIndex, offsetBy: end)]
            }
            var lineStart = 0
            var column = 0
            // The last run of spaces on this line: where a line broken there ends and the next begins, and the column
            // where the next begins.
            var spacesStart: Int?
            var afterSpaces = 0
            var columnAfterSpaces = 0
            var pending: (character: TerminalCharacter, start: Int, end: Int)?
            while true {
                let start = reader.offset
                guard let (character, start, end) = pending ?? reader.next().map({ ($0.read, start, start + $0.length) })
                else { break }
                pending = nil
                if character.isNewline {
                    lines.append(line(lineStart, spacesStart.flatMap { afterSpaces == start ? $0 : nil } ?? start))
                    lineStart = end
                    column = 0
                    spacesStart = nil
                    continue
                }
                let characterWidth = character.width
                if case .ascii(0x20) = character {
                    if spacesStart == nil || afterSpaces != start { spacesStart = start }
                    column += characterWidth
                    afterSpaces = end
                    columnAfterSpaces = column
                    continue
                }
                if column + characterWidth > width, column > 0 {
                    if let end = spacesStart, end > lineStart {
                        lines.append(line(lineStart, end))
                        lineStart = afterSpaces
                        column -= columnAfterSpaces
                    } else {
                        lines.append(line(lineStart, start))
                        lineStart = start
                        column = 0
                    }
                    spacesStart = nil
                    // The character may still not fit on the new line, so it's measured again.
                    pending = (character, start, end)
                    continue
                }
                column += characterWidth
            }
            lines.append(line(lineStart, reader.bytes.count))
            return lines
        }
    }
}
