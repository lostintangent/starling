import Starling

/// How each kind of token draws: a function from a kind and its text to the text styled. `standard` makes keywords
/// bold, strings green, comments dim, headings and strong text bold, emphasis italic, struck text struck through, and
/// Markdown's marks and destinations dim. An app passes its own, from its theme, falling back to `standard`'s.
public struct SyntaxStyles: Sendable {
    let style: @Sendable @MainActor (SyntaxKind, Text) -> Text

    public init(_ style: @escaping @Sendable @MainActor (SyntaxKind, Text) -> Text) {
        self.style = style
    }

    @MainActor
    public func styled(_ text: Text, as kind: SyntaxKind) -> Text { style(kind, text) }

    public static let standard = SyntaxStyles { kind, text in
        switch kind {
        case .keyword, .heading, .strong: text.bold()
        case .string, .codeSpan: text.foregroundStyle(.palette(2))
        case .comment, .linkDestination, .listMarker, .taskMarker, .quoteMarker, .fence: text.dim()
        case .emphasis: text.italic()
        case .linkLabel: text.underline()
        case .strikethrough: text.strikethrough()
        }
    }
}

extension Text {
    /// `code` highlighted as `language`, in `styles`, as a code block shows it.
    public init(code: String, language: Language, styles: SyntaxStyles = .standard) {
        var text = Text(""), state = LineState.start, plain = code.startIndex
        for line in code.split(separator: "\n", omittingEmptySubsequences: false) {
            let (tokens, end) = language.tokens(in: line, after: state)
            state = end
            text.append(tokens, of: code, from: &plain, styles: styles)
        }
        if plain < code.endIndex { text += Text(code[plain...]) }
        self = text
    }

    /// Adds the text up to each token, plain, and each token in its style, from `plain`, where the plain text starts.
    mutating func append(_ tokens: [Token], of string: some StringProtocol, from plain: inout String.Index,
                         styles: SyntaxStyles) {
        for token in tokens where token.range.lowerBound >= plain {
            if plain < token.range.lowerBound { self += Text(string[plain..<token.range.lowerBound]) }
            self += styles.styled(Text(string[token.range]), as: token.kind)
            plain = token.range.upperBound
        }
    }
}

/// A text read a line at a time, which keeps the state each line ends in as far down as it's read, so a line far
/// down reads from the state above it rather than from the top. A change to the text forgets only the states from the
/// first line that changed, and reads again only as far as a line is asked for, so an edit costs the lines between it
/// and the line asked for. An editor and a diff of the same text can share one.
public final class SyntaxDocument {
    public let language: Language
    public private(set) var text = ""
    private var lines: [Substring] = [""]
    /// The state each line ends in, from the top, as far as they've been read since the lines above changed.
    private(set) var ends: [LineState] = []

    public init(_ text: String = "", language: Language) {
        self.language = language
        update(text)
    }

    /// Takes the text as it is now.
    public func update(_ text: String) {
        guard text != self.text else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var same = 0
        while same < min(ends.count, lines.count, self.lines.count), lines[same] == self.lines[same] { same += 1 }
        ends.removeSubrange(same...)
        (self.text, self.lines) = (text, lines)
    }

    public var lineCount: Int { lines.count }

    /// The state the line numbered `line`, from 0, starts in.
    public func state(before line: Int) -> LineState {
        let line = min(line, lines.count)
        while ends.count < line {
            ends.append(language.tokens(in: lines[ends.count], after: ends.last ?? .start).state)
        }
        return line == 0 ? .start : ends[line - 1]
    }

    /// The tokens of the line numbered `line`, in order, as ranges of the document's text.
    public func tokens(line: Int) -> [Token] {
        guard lines.indices.contains(line) else { return [] }
        let (tokens, end) = language.tokens(in: lines[line], after: state(before: line))
        if ends.count == line { ends.append(end) }
        return tokens
    }
}

extension TextEditor {
    /// Highlights the editor's text as `document`'s language, in `styles`, keeping `document` in step with the text,
    /// so only the lines on screen are read and styled after an edit.
    public func syntaxHighlighting(_ document: SyntaxDocument, styles: SyntaxStyles = .standard) -> TextEditor {
        lineStyle { line, number in
            document.update(line.base)
            var text = Text(""), plain = line.startIndex
            text.append(document.tokens(line: number), of: line.base, from: &plain, styles: styles)
            if plain < line.endIndex { text += Text(line.base[plain..<line.endIndex]) }
            return text
        }
    }
}
