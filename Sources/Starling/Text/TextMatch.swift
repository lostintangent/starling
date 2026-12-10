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
        var scratch = Key()
        self.init(Query(query), in: text, scratch: &scratch)
    }

    /// How a query, already folded, matches `text`, folding it into `scratch`, so a query ranking many texts is folded
    /// once and each text's letters reuse one buffer.
    fileprivate init?(_ query: Query, in text: String, scratch: inout Key) {
        guard !query.key.isEmpty else {
            self.init(kind: .exact, offsets: [])
            return
        }
        Self.fold(text, into: &scratch)
        let letters = scratch.letters, wanted = query.key.letters
        guard letters.count >= wanted.count else {
            guard let offsets = Self.inOrder(wanted, in: scratch) else { return nil }
            self.init(kind: .letters, offsets: offsets)
            return
        }
        var start = 0
        while start + wanted.count <= letters.count, !letters[start..<(start + wanted.count)].elementsEqual(wanted) {
            start += 1
        }
        if start + wanted.count <= letters.count {
            let kind: Kind = start > 0 ? .contains : letters.count == wanted.count ? .exact : .prefix
            self.init(kind: kind, offsets: scratch.offsets[start..<(start + wanted.count)].filter { $0 >= 0 })
        } else {
            guard let offsets = Self.inOrder(wanted, in: scratch) else { return nil }
            self.init(kind: .letters, offsets: offsets)
        }
    }

    /// The offsets of the query's letters in order in `text`, each at the first place it can go, spaces aside.
    private static func inOrder(_ wanted: [Letter], in text: Key) -> [Int]? {
        var matched: [Int] = []
        var index = 0
        for letter in wanted where letter != Key.space {
            while index < text.letters.count, text.letters[index] != letter { index += 1 }
            guard index < text.letters.count, text.offsets[index] >= 0 else { return nil }
            matched.append(text.offsets[index])
            index += 1
        }
        return matched
    }

    private init(kind: Kind, offsets: [Int]) {
        self.kind = kind
        self.offsets = offsets
    }

    /// A letter for matching: its scalar, or for a folded letter of several scalars, its hash.
    fileprivate typealias Letter = Int

    /// A string's letters for matching: folded for case, accents and width, with each run of anything but letters
    /// and digits as one space, and each letter's offset among the string's characters. A space has no offset of
    /// its own, -1, so it's never drawn in bold.
    fileprivate struct Key {
        static let space = Letter(UInt8(ascii: " "))
        var letters: [Letter] = []
        var offsets: [Int] = []
        /// What each character other than ASCII folded to, or nothing for one that's no letter, kept while one key is
        /// reused across texts, since Foundation's folding is slow.
        var folds: [String: [Letter]] = [:]
        var isEmpty: Bool { letters.isEmpty }

        mutating func append(_ letter: Letter, at offset: Int) {
            letters.append(letter)
            offsets.append(offset)
        }

        mutating func appendSpace() {
            if let last = letters.last, last != Self.space { append(Self.space, at: -1) }
        }
    }

    /// A query folded once for all the texts it ranks.
    fileprivate struct Query {
        let key: Key
        init(_ query: String) {
            var key = Key()
            TextMatch.fold(query, into: &key)
            self.key = key
        }
    }

    /// Folds `string` into `key`, which it empties first. ASCII folds by lowering its case, and only its letters and
    /// digits count, straight from its bytes. Anything else asks Foundation.
    fileprivate static func fold(_ string: String, into key: inout Key) {
        key.letters.removeAll(keepingCapacity: true)
        key.offsets.removeAll(keepingCapacity: true)
        func fold(_ byte: UInt8, at offset: Int) {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): key.append(Letter(byte + 32), at: offset)
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"): key.append(Letter(byte), at: offset)
            default: key.appendSpace()
            }
        }
        string.readingCharacters { reader in
            var offset = 0
            while true {
                let start = reader.offset
                for index in start..<(start + reader.readPrintableASCII()) {
                    fold(reader.bytes[index], at: offset)
                    offset += 1
                }
                guard let (character, _) = reader.next() else { break }
                defer { offset += 1 }
                let text = switch character {
                case .ascii(let byte): String(UnicodeScalar(byte))
                case .scalar(let scalar): String(scalar)
                case .cluster(let range, _): String(reader.text[range])
                }
                let letters: [Letter]
                if let folded = key.folds[text] {
                    letters = folded
                } else {
                    let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                              locale: nil)
                    letters = !folded.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) ? []
                        : folded.map { letter in
                            let scalars = letter.unicodeScalars
                            return scalars.count == 1 ? Letter(scalars.first!.value) : letter.hashValue
                        }
                    key.folds[text] = letters
                }
                if letters.isEmpty { key.appendSpace() }
                for letter in letters { key.append(letter, at: offset) }
            }
        }
        if key.letters.last == Key.space {
            key.letters.removeLast()
            key.offsets.removeLast()
        }
    }
}

extension Sequence {
    /// The elements whose text matches `query`, best first as `TextMatch` ranks them, each kind in the order the
    /// elements came, with how each matched.
    public func ranked(matching query: String, by text: (Element) -> String)
        -> [(element: Element, match: TextMatch)] {
        let query = TextMatch.Query(query)
        var kinds: [[(element: Element, match: TextMatch)]] = [[], [], [], []], scratch = TextMatch.Key()
        for element in self {
            if let match = TextMatch(query, in: text(element), scratch: &scratch) {
                kinds[match.kind.rawValue].append((element, match))
            }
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
