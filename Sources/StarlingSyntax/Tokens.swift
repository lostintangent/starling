/// What a token is: a code language's keywords, strings and comments, and Markdown's marks and spans.
public enum SyntaxKind: Hashable, Sendable, CaseIterable {
    case keyword, string, comment
    /// A heading's whole line, its `#`s included.
    case heading
    /// `**strong**` and `__strong__`, and `*emphasis*` and `_emphasis_`, with their delimiters.
    case strong, emphasis
    /// A `` `code span` ``, with its backticks.
    case codeSpan
    /// A link's or an image's `[label]` and its `(destination)`, each with its brackets.
    case linkLabel, linkDestination
    /// A list's `-`, `*`, `+` or `1.`, and a task's `[ ]` or `[x]` after it.
    case listMarker, taskMarker
    /// A quote's `>`.
    case quoteMarker
    /// `~~struck~~`, with its tildes.
    case strikethrough
    /// A code fence's line, opening or closing.
    case fence
}

/// A stretch of a line that's one kind of thing, as a range of the line it was read from.
public struct Token: Hashable, Sendable {
    public var range: Range<String.Index>
    public var kind: SyntaxKind
}

/// Where a line leaves off, for reading the next: inside a block comment, or inside a code fence and what its code
/// has left open. A line read after another starts in the state that one ended in.
public struct LineState: Hashable, Sendable {
    var isInBlockComment = false
    var fence: Fence?

    /// The state a text starts in.
    public static let start = LineState()

    struct Fence: Hashable, Sendable {
        /// The fence's character, a backtick or a tilde, and how many of them open it.
        var marker: UInt8
        var length: Int
        /// The language its code is in, or nil to leave the code as it is.
        var language: Language?
        var isInBlockComment = false
    }
}

extension Language {
    /// The tokens in `line`, in order, read from `state`, the state the line before ended in, and the state this one
    /// ends in. A line is read alone, so a one-line editor or a hunk of a diff can carry on from a line it doesn't
    /// show.
    public func tokens(in line: Substring, after state: LineState = .start) -> (tokens: [Token], state: LineState) {
        var state = state, tokens = Tokens(line)
        if line.utf8.withContiguousStorageIfAvailable({ read($0, &state, &tokens) }) == nil {
            Array(line.utf8).withUnsafeBufferPointer { read($0, &state, &tokens) }
        }
        return (tokens.tokens, state)
    }

    private func read(_ bytes: UnsafeBufferPointer<UInt8>, _ state: inout LineState, _ tokens: inout Tokens) {
        if let grammar {
            Lexer.code(bytes, grammar, &state.isInBlockComment, &tokens)
        } else {
            Lexer.markdown(bytes, &state, &tokens)
        }
    }
}

/// The tokens of a line as the lexer finds them, by their bytes' offsets in it.
struct Tokens {
    private let utf8: Substring.UTF8View
    private(set) var tokens: [Token] = []

    init(_ line: Substring) {
        utf8 = line.utf8
    }

    mutating func add(_ start: Int, _ end: Int, _ kind: SyntaxKind) {
        let from = utf8.index(utf8.startIndex, offsetBy: start)
        tokens.append(Token(range: from..<utf8.index(from, offsetBy: end - start), kind: kind))
    }
}
