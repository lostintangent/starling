/// Reads lines as UTF-8 bytes. Every mark it looks for is ASCII, so a byte never stands for part of another
/// character, and anything past ASCII counts as part of a word.
enum Lexer {
    // MARK: Code

    static func code(_ bytes: UnsafeBufferPointer<UInt8>, _ grammar: Grammar, _ isInComment: inout Bool,
                     _ spans: inout Tokens) {
        let count = bytes.count
        var index = 0
        if isInComment {
            guard let end = find(star, slash, in: bytes, from: 0) else { return spans.add(0, count, .comment) }
            spans.add(0, end + 2, .comment)
            index = end + 2
            isInComment = false
        }
        grammar.starts.withUnsafeBufferPointer { starts in
            code(bytes, from: index, grammar, starts, &isInComment, &spans)
        }
    }

    private static func code(_ bytes: UnsafeBufferPointer<UInt8>, from index: Int, _ grammar: Grammar,
                             _ starts: UnsafeBufferPointer<Grammar.Start>, _ isInComment: inout Bool, _ spans: inout Tokens) {
        let count = bytes.count
        var index = index
        while index < count {
            let byte = bytes[index], start = starts[Int(byte)]
            if start.isEmpty {
                index += 1
                continue
            }
            if start.contains(.comment) {
                if grammar.lineComments.contains(where: { has($0, in: bytes, at: index) }) {
                    return spans.add(index, count, .comment)
                }
                if grammar.blockComments, byte == slash, index + 1 < count, bytes[index + 1] == star {
                    guard let end = find(star, slash, in: bytes, from: index + 2) else {
                        isInComment = true
                        return spans.add(index, count, .comment)
                    }
                    spans.add(index, end + 2, .comment)
                    index = end + 2
                    continue
                }
            }
            if start.contains(.quote) {
                // A string runs to its closing quote, past escaped ones, or to the end of its line.
                var end = index + 1
                while end < count, bytes[end] != byte { end += bytes[end] == backslash ? 2 : 1 }
                end = min(end + 1, count)
                spans.add(index, end, .string)
                index = end
            } else if start.contains(.word) {
                var end = index + 1
                while end < count, isAlphanumeric(bytes[end]) { end += 1 }
                if let word = Grammar.pack(UnsafeBufferPointer(rebasing: bytes[index..<end]), lowercasing: grammar.ignoresCase),
                   grammar.isKeyword(word) {
                    spans.add(index, end, .keyword)
                }
                index = end
            } else {
                index += 1
            }
        }
    }

    // MARK: Markdown

    static func markdown(_ bytes: UnsafeBufferPointer<UInt8>, _ state: inout LineState, _ spans: inout Tokens) {
        let count = bytes.count
        if let fence = state.fence {
            if closes(fence, bytes) {
                state.fence = nil
                return spans.add(0, count, .fence)
            }
            // A fence's code is read as its language, or left as it is.
            if let grammar = fence.language?.grammar {
                var isInComment = fence.isInBlockComment
                code(bytes, grammar, &isInComment, &spans)
                state.fence?.isInBlockComment = isInComment
            }
            return
        }
        var index = indentation(bytes, from: 0)
        if let fence = opening(bytes, at: index) {
            state.fence = fence
            return spans.add(0, count, .fence)
        }
        if index < count, bytes[index] == hash {
            var end = index
            while end < count, bytes[end] == hash { end += 1 }
            if end - index <= 6, end == count || bytes[end] == space {
                return spans.add(index, count, .heading)
            }
        }
        while index < count, bytes[index] == greater {
            spans.add(index, index + 1, .quoteMarker)
            index = indentation(bytes, from: index + 1)
        }
        index = listMarker(bytes, from: index, &spans)
        inline(bytes, from: index, &spans)
    }

    /// Reads a list's marker at `index`, past spaces, and a task's after it, and returns where the item's text starts.
    private static func listMarker(_ bytes: UnsafeBufferPointer<UInt8>, from index: Int, _ spans: inout Tokens) -> Int {
        let count = bytes.count
        var start = index
        while start < count, bytes[start] == space { start += 1 }
        guard start < count else { return index }
        var end = start
        if bytes[start] == dash || bytes[start] == star || bytes[start] == plus {
            end = start + 1
        } else {
            while end < count, end - start < 9, isDigit(bytes[end]) { end += 1 }
            guard end > start, end < count, bytes[end] == dot || bytes[end] == closingParenthesis else { return index }
            end += 1
        }
        guard end == count || bytes[end] == space else { return index }
        spans.add(start, end, .listMarker)
        var task = end
        while task < count, bytes[task] == space { task += 1 }
        if task + 2 < count, bytes[task] == openingBracket, bytes[task + 2] == closingBracket,
           bytes[task + 1] == space || bytes[task + 1] | 0x20 == 0x78, task + 3 == count || bytes[task + 3] == space {
            spans.add(task, task + 3, .taskMarker)
            return task + 3
        }
        return end
    }

    /// Reads the spans inside a line from `index`: code, links, strong and emphasized text, and struck text, each
    /// with its delimiters, the first to start winning where they overlap.
    private static func inline(_ bytes: UnsafeBufferPointer<UInt8>, from index: Int, _ spans: inout Tokens) {
        let count = bytes.count
        var index = index
        while index < count {
            let byte = bytes[index]
            switch byte {
            case backslash:
                index += 2
            case backtick:
                let ticks = run(of: byte, in: bytes, at: index)
                var end = index + ticks
                // A code span closes at the next run of as many backticks.
                while end < count {
                    let length = run(of: byte, in: bytes, at: end)
                    if length == ticks { break }
                    end += max(1, length)
                }
                if end < count {
                    spans.add(index, end + ticks, .codeSpan)
                    index = end + ticks
                } else {
                    index += ticks
                }
            case openingBracket:
                index = link(bytes, at: index, label: index, &spans)
            case exclamation where next(bytes, index) == openingBracket:
                index = link(bytes, at: index, label: index + 1, &spans)
            case tilde where next(bytes, index) == tilde:
                if let end = find(tilde, tilde, in: bytes, from: index + 2), end > index + 2 {
                    spans.add(index, end + 2, .strikethrough)
                    index = end + 2
                } else {
                    index += 2
                }
            case star, underscore:
                index = emphasis(bytes, at: index, &spans)
            default:
                index += 1
            }
        }
    }

    /// Reads a link, or an image from its `!`, at `index`, whose label's bracket is at `label`, and returns where
    /// reading goes on.
    private static func link(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int, label: Int, _ spans: inout Tokens) -> Int {
        guard let close = find(closingBracket, in: bytes, from: label + 1), next(bytes, close) == openingParenthesis,
              let end = find(closingParenthesis, in: bytes, from: close + 2) else { return index + 1 }
        spans.add(index, close + 1, .linkLabel)
        spans.add(close + 1, end + 1, .linkDestination)
        return end + 1
    }

    /// Reads strong or emphasized text opening at `index`, and returns where reading goes on. It opens before a
    /// character that isn't a space and closes after one, and `_` never opens or closes inside a word.
    private static func emphasis(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int, _ spans: inout Tokens) -> Int {
        let count = bytes.count, byte = bytes[index], length = run(of: byte, in: bytes, at: index)
        let after = index + length
        guard after < count, bytes[after] != space,
              byte == star || index == 0 || !isAlphanumeric(bytes[index - 1]) else { return after }
        let wanted = min(length, 2)
        var end = after + 1
        while end < count {
            let closing = run(of: byte, in: bytes, at: end)
            if closing >= wanted, (closing == 1) == (wanted == 1), bytes[end - 1] != space,
               byte == star || end + closing == count || !isAlphanumeric(bytes[end + closing]) {
                spans.add(index, end + closing, wanted == 1 ? .emphasis : .strong)
                return end + closing
            }
            end += max(1, closing)
        }
        return after
    }

    /// The fence a line opens at `index`, three or more backticks or tildes, with the language its tag names.
    private static func opening(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> LineState.Fence? {
        guard index < bytes.count, bytes[index] == backtick || bytes[index] == tilde else { return nil }
        let marker = bytes[index], length = run(of: marker, in: bytes, at: index)
        guard length >= 3 else { return nil }
        var start = index + length
        while start < bytes.count, bytes[start] == space { start += 1 }
        var end = start
        while end < bytes.count, bytes[end] != space { end += 1 }
        // A backtick fence's tag has no backticks, and Markdown inside a fence stays as it is.
        let tag = UnsafeBufferPointer(rebasing: bytes[start..<end])
        if marker == backtick, tag.contains(backtick) { return nil }
        let language = Language(named: String(decoding: tag, as: UTF8.self)).flatMap { $0 == .markdown ? nil : $0 }
        return LineState.Fence(marker: marker, length: length, language: language)
    }

    /// Whether a line closes `fence`: as many of its character or more, and nothing after them but spaces.
    private static func closes(_ fence: LineState.Fence, _ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let start = indentation(bytes, from: 0)
        let length = start < bytes.count ? run(of: fence.marker, in: bytes, at: start) : 0
        guard length >= fence.length else { return false }
        return bytes[(start + length)...].allSatisfy { $0 == space }
    }

    // MARK: Bytes

    // Literals, so they're constants rather than values made on first use.
    private static let space: UInt8 = 0x20, hash: UInt8 = 0x23, greater: UInt8 = 0x3E, star: UInt8 = 0x2A
    private static let slash: UInt8 = 0x2F, backslash: UInt8 = 0x5C, dash: UInt8 = 0x2D, plus: UInt8 = 0x2B
    private static let dot: UInt8 = 0x2E, underscore: UInt8 = 0x5F, tilde: UInt8 = 0x7E, backtick: UInt8 = 0x60
    private static let exclamation: UInt8 = 0x21, openingBracket: UInt8 = 0x5B, closingBracket: UInt8 = 0x5D
    private static let openingParenthesis: UInt8 = 0x28, closingParenthesis: UInt8 = 0x29

    /// Past up to three spaces at `index`, as Markdown's blocks may be indented.
    private static func indentation(_ bytes: UnsafeBufferPointer<UInt8>, from index: Int) -> Int {
        var end = index
        while end < bytes.count, end - index < 3, bytes[end] == space { end += 1 }
        return end
    }

    /// How many of `byte` run from `index`.
    private static func run(of byte: UInt8, in bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Int {
        var end = index
        while end < bytes.count, bytes[end] == byte { end += 1 }
        return end - index
    }

    private static func next(_ bytes: UnsafeBufferPointer<UInt8>, _ index: Int) -> UInt8? {
        index + 1 < bytes.count ? bytes[index + 1] : nil
    }

    private static func find(_ byte: UInt8, in bytes: UnsafeBufferPointer<UInt8>, from index: Int) -> Int? {
        var end = index
        while end < bytes.count {
            if bytes[end] == byte { return end }
            end += 1
        }
        return nil
    }

    /// Where `first` then `second` next start, from `index`.
    private static func find(_ first: UInt8, _ second: UInt8, in bytes: UnsafeBufferPointer<UInt8>, from index: Int) -> Int? {
        var end = index
        while end + 1 < bytes.count {
            if bytes[end] == first, bytes[end + 1] == second { return end }
            end += 1
        }
        return nil
    }

    private static func has(_ mark: [UInt8], in bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Bool {
        guard index + mark.count <= bytes.count else { return false }
        for offset in mark.indices where bytes[index + offset] != mark[offset] { return false }
        return true
    }

    /// Whether a word can start with `byte`: a letter, `_`, or anything past ASCII.
    private static func isWordStart(_ byte: UInt8) -> Bool {
        (byte | 0x20) >= 0x61 && (byte | 0x20) <= 0x7A || byte == 0x5F || byte >= 0x80
    }
    private static func isAlphanumeric(_ byte: UInt8) -> Bool { isWordStart(byte) || isDigit(byte) }
    private static func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }
}
