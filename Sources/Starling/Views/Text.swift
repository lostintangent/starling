/// Styled text, wrapped to the width it's offered. It's made of runs, each with its own emphasis over the style its
/// view inherits, so `Text("\(Text(name).bold()) → \(Text(addressee).dim())")` keeps both.
public struct Text: View, Primitive, Equatable {
    var readsNothing: Bool { true }
    var isHitTestable: Bool { true }

    var runs: [Run]

    struct Run: Equatable {
        var string: String
        var emphasis = Emphasis()
    }

    /// Text exactly as it's written. A literal goes to `init(_: Content)` instead, so it can interpolate `Text`.
    @_disfavoredOverload
    public init(_ content: some StringProtocol) {
        runs = [Run(string: String(content))]
    }

    /// Text with other text interpolated into it, each piece keeping its style.
    public init(_ content: Content) {
        runs = content.runs
    }

    /// How a line too long for its space ends: at its head, its middle or its tail, with an ellipsis.
    public enum TruncationMode: Hashable, Sendable {
        case head, middle, tail
    }

    /// Literal text with `Text`, strings and other values interpolated.
    public struct Content: ExpressibleByStringInterpolation {
        var runs: [Run]

        public init(stringLiteral value: String) {
            runs = [Run(string: value)]
        }

        public init(stringInterpolation: StringInterpolation) {
            runs = stringInterpolation.runs
        }

        public struct StringInterpolation: StringInterpolationProtocol {
            var runs: [Run] = []

            public init(literalCapacity: Int, interpolationCount: Int) {}

            public mutating func appendLiteral(_ literal: String) {
                if !literal.isEmpty { runs.append(Run(string: literal)) }
            }

            @MainActor
            public mutating func appendInterpolation(_ text: Text) {
                runs.append(contentsOf: text.runs)
            }

            public mutating func appendInterpolation(_ value: some StringProtocol) {
                runs.append(Run(string: String(value)))
            }

            public mutating func appendInterpolation(_ value: some CustomStringConvertible) {
                runs.append(Run(string: value.description))
            }
        }
    }

    /// The text without its styles.
    var string: String { runs.map(\.string).joined() }

    /// The text with `change` made to each run. A modifier on a text made of others fills in only what each run hasn't
    /// set itself, as in SwiftUI, so `Text("\(name) left").foregroundStyle(secondary)` keeps the name's own ink.
    func emphasized(_ change: (inout Emphasis) -> Void) -> Text {
        var text = self
        for index in text.runs.indices { change(&text.runs[index].emphasis) }
        return text
    }

    public func bold(_ isActive: Bool = true) -> Text { emphasized { $0.fill(.bold, isActive) } }
    public func dim(_ isActive: Bool = true) -> Text { emphasized { $0.fill(.dim, isActive) } }
    public func italic(_ isActive: Bool = true) -> Text { emphasized { $0.fill(.italic, isActive) } }
    public func underline(_ isActive: Bool = true) -> Text { emphasized { $0.fill(.underline, isActive) } }
    public func strikethrough(_ isActive: Bool = true) -> Text { emphasized { $0.fill(.strikethrough, isActive) } }
    /// Swaps the ink and the fill, as a terminal's reverse video does.
    public func inverse(_ isActive: Bool = true) -> Text { emphasized { $0.fill(.inverse, isActive) } }
    public func foregroundStyle(_ color: Color) -> Text { emphasized { $0.foreground = $0.foreground ?? color } }
    public func background(_ color: Color) -> Text { emphasized { $0.background = $0.background ?? color } }
    /// The text followed by `other`, each keeping its own styles, as SwiftUI joins texts.
    public static func + (text: Text, other: Text) -> Text {
        var joined = text
        joined += other
        return joined
    }

    /// Adds `other` to the end of the text, each keeping its own styles, for a text built a piece at a time, as
    /// highlighted code is, which `text = text + piece` would copy whole for every piece.
    public static func += (text: inout Text, other: Text) {
        text.runs += other.runs
    }

    /// Makes the text a link the terminal opens, with OSC 8.
    public func link(_ url: String) -> Text { emphasized { $0.link = $0.link ?? url } }

    // MARK: Layout

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        // With no columns, a text is a line of nothing, which a stack asks for to learn the least it needs.
        if proposal.columns == 0 {
            let isEmpty = runs.allSatisfy(\.string.isEmpty)
            return Size(columns: 0, rows: max(isEmpty ? 0 : 1, node.inherited.minimumLines))
        }
        let lines = layout(of: node, width: proposal.columns, rows: proposal.rows)
        var width = 0
        for line in lines { width = max(width, line.width) }
        if let columns = proposal.columns { width = min(width, columns) }
        return Size(columns: width, rows: max(lines.count, node.inherited.minimumLines))
    }

    func draw(_ node: Node, in region: Region) {
        let lines = layout(of: node, width: region.size.columns, rows: region.size.rows)
        let shimmer = node.inherited.shimmer, shown = region.shown
        for row in shown.minRow..<min(lines.count, shown.maxRow) {
            let line = lines[row]
            var column = 0
            for piece in line.pieces {
                let style = runs[piece.run].emphasis.applied(to: region.style, isHovered: node.inherited.isHovered)
                guard let shimmer else {
                    column = region.draw(piece.text, at: Point(column: column, row: row), style: style)
                    continue
                }
                // A shimmer mixes each character's ink toward its highlight by how near the highlight it is.
                for character in piece.text {
                    let amount = shimmer.amount(at: column, width: line.width)
                    let ink = amount == 0 ? style
                        : style.foreground(region.mix(style.foreground, with: shimmer.highlight, by: amount))
                    column = region.draw(String(character), at: Point(column: column, row: row), style: ink)
                }
            }
        }
    }

    func drawsDifferently(from old: any View) -> Bool { (old as? Text) != self }

    /// The lines the text takes at a width, which a node keeps for the width it was last laid out at.
    private func layout(of node: Node, width: Int?, rows: Int?) -> [Line] {
        let key = TextLayout.Key(width: width, rows: rows, lineLimit: node.inherited.lineLimit,
                                 truncationMode: node.inherited.truncationMode)
        // A text's lines hold until its node is given a different text.
        let cache = (node.cache as? TextLayout).flatMap { $0.version == node.version ? $0 : nil }
            ?? TextLayout(version: node.version, runs: runs)
        node.cache = cache
        // Most text is one line that fits, as a label is, and that's the same line at any width it fits in.
        if let width = cache.line.first?.width, width <= key.width ?? .max { return cache.line }
        if let lines = cache.lines[key] { return lines }
        let lines = Self.lines(of: runs, key: key)
        if cache.lines.count > 8 { cache.lines.removeAll() }
        cache.lines[key] = lines
        return lines
    }

    struct Line: Equatable {
        var pieces: [Piece]
        var width: Int
    }

    struct Piece: Equatable {
        var text: Substring
        var run: Int
    }

    static func lines(of runs: [Run], key: TextLayout.Key) -> [Line] {
        let string = runs.map(\.string).joined()
        var bounds: [String.Index] = []
        var index = string.startIndex
        for run in runs {
            index = string.utf8.index(index, offsetBy: run.string.utf8.count)
            bounds.append(index)
        }
        // Lines come in order, so the runs before one line are before every line after it.
        var firstRun = 0
        func pieces(_ range: Range<String.Index>) -> [Piece] {
            while firstRun < bounds.count, bounds[firstRun] <= range.lowerBound { firstRun += 1 }
            var pieces: [Piece] = []
            var start = range.lowerBound, run = firstRun
            while run < bounds.count, start < range.upperBound {
                let stop = min(bounds[run], range.upperBound)
                if stop > start { pieces.append(Piece(text: string[start..<stop], run: run)) }
                start = stop
                run += 1
            }
            return pieces
        }
        let maximum = key.maximum
        var ranges: [Range<String.Index>]
        if let width = key.width, key.wraps {
            ranges = string.wrapped(toWidth: width).map { $0.startIndex..<$0.endIndex }
        } else {
            ranges = string.split(separator: "\n", omittingEmptySubsequences: false).map { $0.startIndex..<$0.endIndex }
        }
        guard !string.isEmpty else { return [] }
        var lines: [Line] = []
        for (number, range) in ranges.enumerated() {
            let isLast = number == maximum - 1 && number < ranges.count - 1
            // The last line that fits carries the rest of the text, which its truncation shows was cut.
            let range = isLast ? range.lowerBound..<string.endIndex : range
            let width = ColumnWidth.of(string[range])
            if let limit = key.width, width > limit || isLast {
                lines.append(truncated(pieces(range), to: limit, mode: isLast ? .tail : key.truncationMode,
                                       force: isLast))
            } else {
                lines.append(Line(pieces: pieces(range), width: width))
            }
            if lines.count == maximum { break }
        }
        return lines
    }

    /// A line cut to `width` with an ellipsis where its mode says, or with one at its end when `force` says the
    /// text went on past it.
    private static func truncated(_ pieces: [Piece], to width: Int, mode: TruncationMode, force: Bool) -> Line {
        let total = pieces.reduce(0) { $0 + ColumnWidth.of($1.text) }
        guard total > width || force, width > 0 else { return Line(pieces: pieces, width: total) }
        let ellipsisRun = pieces.last?.run ?? 0
        func take(_ pieces: [Piece], columns: Int, fromEnd: Bool) -> [Piece] {
            var taken: [Piece] = []
            var remaining = columns
            for piece in fromEnd ? pieces.reversed() : pieces {
                var count = 0, isWhole = true
                func fit(_ character: Character) -> Bool {
                    let characterWidth = ColumnWidth.of(character)
                    guard characterWidth <= remaining else { isWhole = false; return false }
                    remaining -= characterWidth
                    count += 1
                    return true
                }
                if fromEnd {
                    for character in piece.text.reversed() where !fit(character) { break }
                } else {
                    for character in piece.text where !fit(character) { break }
                }
                let kept = fromEnd ? piece.text.suffix(count) : piece.text.prefix(count)
                if !kept.isEmpty { taken.append(Piece(text: kept, run: piece.run)) }
                if !isWhole { break }
            }
            return fromEnd ? taken.reversed() : taken
        }
        let room = width - 1
        let ellipsis = Piece(text: "…", run: ellipsisRun)
        var result: [Piece]
        switch mode {
        case .tail:
            result = take(pieces, columns: room, fromEnd: false) + [ellipsis]
        case .head:
            result = [Piece(text: "…", run: pieces.first?.run ?? 0)] + take(pieces, columns: room, fromEnd: true)
        case .middle:
            result = take(pieces, columns: room - room / 2, fromEnd: false) + [ellipsis]
                + take(pieces, columns: room / 2, fromEnd: true)
        }
        return Line(pieces: result, width: result.reduce(0) { $0 + ColumnWidth.of($1.text) })
    }
}

/// A text's lines at the widths it was last laid out at.
final class TextLayout {
    /// What decides a text's lines: its width, how many lines it may take, whether it wraps, and how it's cut.
    struct Key: Hashable {
        var width: Int?
        var maximum: Int
        var wraps: Bool
        var truncationMode: Text.TruncationMode

        /// The key for a proposal of `width` and `rows` under a line limit. No rows lays out as one, which is all a
        /// text shows of itself at any height, so proposals that leave the same lines share one key.
        init(width: Int?, rows: Int?, lineLimit: Int?, truncationMode: Text.TruncationMode) {
            self.width = width
            maximum = max(1, min(lineLimit ?? .max, rows ?? .max))
            wraps = lineLimit != 1
            self.truncationMode = truncationMode
        }
    }

    /// The value of its node the lines are for.
    let version: Int
    var lines: [Key: [Text.Line]] = [:]
    /// The text as one line, when it has no line breaks, or nothing.
    let line: [Text.Line]

    init(version: Int, runs: [Text.Run]) {
        self.version = version
        var pieces: [Text.Piece] = [], width = 0
        for (index, run) in runs.enumerated() where !run.string.isEmpty {
            guard let runWidth = ColumnWidth.ofLine(run.string) else {
                line = []
                return
            }
            pieces.append(Text.Piece(text: run.string[...], run: index))
            width += runWidth
        }
        line = pieces.isEmpty ? [] : [Text.Line(pieces: pieces, width: width)]
    }
}

/// What a run of text changes about the style it inherits.
struct Emphasis: Hashable, Sendable {
    var foreground: Color?
    /// The font on a canvas, which a terminal leaves to its own.
    var font: Font?
    /// The ink while the view the text is in is lit under the pointer.
    var hoveredForeground: Color?
    var background: Color?
    var adding: Style.Attributes = []
    var removing: Style.Attributes = []
    var link: String?

    /// Turns `attribute` on or off, unless the run already says which.
    mutating func fill(_ attribute: Style.Attributes, _ isActive: Bool) {
        guard adding.isDisjoint(with: attribute), removing.isDisjoint(with: attribute) else { return }
        if isActive { adding.insert(attribute) } else { removing.insert(attribute) }
    }

    func applied(to style: Style, isHovered: Bool = false) -> Style {
        var style = style
        if let foreground { style.foreground = foreground }
        if isHovered, let hoveredForeground { style.foreground = hoveredForeground }
        if let background { style.background = background }
        style.attributes.subtract(removing)
        style.attributes.formUnion(adding)
        if let link { style.link = link }
        return style
    }
}
