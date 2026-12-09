import Foundation

/// How a query's letters fall in a text, for a palette or a filter that narrows as you type. A text matches when it
/// has the query's letters in order, ignoring case, accents and punctuation, so "studio-demo" finds "Studio demo".
/// Matches rank as the Mac's channel choices do: the whole text first, then texts that start with the query, then
/// texts that contain it, and after those, texts that only have its letters in order.
public struct TextMatch: Hashable, Sendable {
    public enum Kind: Int, Comparable, Sendable {
        case exact, prefix, contains, letters

        public static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public let kind: Kind
    /// The offsets of the text's characters that matched, for drawing them in bold.
    public let offsets: [Int]

    /// How `query` matches `text`, or nil when `text` lacks its letters in order. An empty query matches every text
    /// as a whole, with no letters to draw in bold.
    public init?(_ query: String, in text: String) {
        let query = Self.key(query)
        guard !query.isEmpty else {
            self.init(kind: .exact, offsets: [])
            return
        }
        let text = Self.key(text)
        let letters = text.map(\.letter), wanted = query.map(\.letter)
        func offsets(from start: Int) -> [Int] { text[start..<(start + query.count)].compactMap(\.offset) }
        if letters == wanted {
            self.init(kind: .exact, offsets: text.compactMap(\.offset))
        } else if letters.starts(with: wanted) {
            self.init(kind: .prefix, offsets: offsets(from: 0))
        } else if let start = (0...max(0, letters.count - wanted.count)).first(where: { start in
            start + wanted.count <= letters.count && letters[start..<(start + wanted.count)].elementsEqual(wanted)
        }) {
            self.init(kind: .contains, offsets: offsets(from: start))
        } else {
            // The query's letters in order, each at the first place it can go, spaces aside.
            var matched: [Int] = []
            var index = 0
            for letter in wanted where letter != " " {
                while index < text.count, text[index].letter != letter { index += 1 }
                guard index < text.count, let offset = text[index].offset else { return nil }
                matched.append(offset)
                index += 1
            }
            self.init(kind: .letters, offsets: matched)
        }
    }

    private init(kind: Kind, offsets: [Int]) {
        self.kind = kind
        self.offsets = offsets
    }

    /// A string's letters for matching: folded for case, accents and width, with each run of anything but letters
    /// and digits as one space, and each letter's offset among the string's characters. A space has no offset of
    /// its own, so it's never drawn in bold.
    private static func key(_ string: String) -> [(letter: Character, offset: Int?)] {
        var key: [(letter: Character, offset: Int?)] = []
        for (offset, character) in string.enumerated() {
            let folded = String(character).folding(options: [.caseInsensitive, .diacriticInsensitive,
                                                              .widthInsensitive], locale: nil)
            if folded.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) {
                for letter in folded { key.append((letter, offset)) }
            } else if let last = key.last, last.letter != " " {
                key.append((" ", nil))
            }
        }
        if key.last?.letter == " " { key.removeLast() }
        return key
    }
}

extension Sequence {
    /// The elements whose text matches `query`, best first as `TextMatch` ranks them, each kind in the order the
    /// elements came, with how each matched.
    public func ranked(matching query: String, by text: (Element) -> String) -> [(element: Element, match: TextMatch)] {
        enumerated()
            .compactMap { offset, element in TextMatch(query, in: text(element)).map { (offset, element, $0) } }
            .sorted { ($0.2.kind, $0.0) < ($1.2.kind, $1.0) }
            .map { ($0.1, $0.2) }
    }
}

extension Text {
    /// `string` with the characters `match` found drawn bold, or changed by `emphasis`.
    public init(_ string: String, highlighting match: TextMatch?,
                emphasis: (Text) -> Text = { $0.bold() }) {
        let matched = Set(match?.offsets ?? [])
        var runs: [Run] = []
        var current = "", isMatched = false
        func flush() {
            guard !current.isEmpty else { return }
            runs.append(contentsOf: isMatched ? emphasis(Text(verbatim: current)).runs : [Run(string: current)])
            current = ""
        }
        for (offset, character) in string.enumerated() {
            if matched.contains(offset) != isMatched {
                flush()
                isMatched.toggle()
            }
            current.append(character)
        }
        flush()
        self.init(verbatim: "")
        self.runs = runs.isEmpty ? [Run(string: "")] : runs
    }
}
