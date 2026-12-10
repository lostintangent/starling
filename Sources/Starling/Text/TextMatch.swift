import Foundation

/// How a query's letters fall in a text, for a palette or a filter that narrows as you type. A text matches when it
/// has the query's letters in order, ignoring case, accents and punctuation, so "studio-demo" finds "Studio demo".
/// Matches rank the whole text first, then texts that start with the query, then texts that contain it, and after
/// those, texts that only have its letters in order.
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
        self.init(key: Self.key(query), in: text)
    }

    /// How a query, already made a key, matches `text`, so a query ranking many texts is folded once.
    fileprivate init?(key query: Key, in text: String) {
        guard !query.isEmpty else {
            self.init(kind: .exact, offsets: [])
            return
        }
        let text = Self.key(text)
        let letters = text.map(\.letter), wanted = query.map(\.letter)
        if let start = (0...max(0, letters.count - wanted.count)).first(where: { start in
            start + wanted.count <= letters.count && letters[start..<(start + wanted.count)].elementsEqual(wanted)
        }) {
            let kind: Kind = start > 0 ? .contains : letters.count == wanted.count ? .exact : .prefix
            self.init(kind: kind, offsets: text[start..<(start + wanted.count)].compactMap(\.offset))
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
    fileprivate typealias Key = [(letter: Character, offset: Int?)]

    fileprivate static func key(_ string: String) -> Key {
        var key: Key = []
        for (offset, character) in string.enumerated() {
            // ASCII folds by lowering its case, and only its letters and digits count, without asking Foundation.
            if let ascii = character.asciiValue {
                switch ascii {
                case UInt8(ascii: "A")...UInt8(ascii: "Z"): key.append((Character(Unicode.Scalar(ascii + 32)), offset))
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                    key.append((character, offset))
                default: if let last = key.last, last.letter != " " { key.append((" ", nil)) }
                }
                continue
            }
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
    public func ranked(matching query: String, by text: (Element) -> String)
        -> [(element: Element, match: TextMatch)] {
        let key = TextMatch.key(query)
        var kinds: [[(element: Element, match: TextMatch)]] = [[], [], [], []]
        for element in self {
            if let match = TextMatch(key: key, in: text(element)) { kinds[match.kind.rawValue].append((element, match)) }
        }
        return kinds.flatMap { $0 }
    }
}

extension Text {
    /// `string` with the characters `match` found drawn bold, or changed by `emphasis`.
    public init(_ string: String, highlighting match: TextMatch?, emphasis: (Text) -> Text = { $0.bold() }) {
        let matched = Set(match?.offsets ?? [])
        var text = Text(""), current = "", isMatched = false
        func flush() {
            guard !current.isEmpty else { return }
            text = text + (isMatched ? emphasis(Text(current)) : Text(current))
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
        self = text
    }
}
