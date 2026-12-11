/// A language StarlingSyntax reads: Markdown, or code with its keywords, comments and strings.
public struct Language: Hashable, Sendable {
    enum ID: UInt8, Hashable, Sendable {
        case markdown, swift, javascript, python, shell, go, rust, json, yaml, sql, common
    }

    let id: ID

    public static let markdown = Language(id: .markdown)
    public static let swift = Language(id: .swift)
    /// JavaScript and TypeScript, with JSX.
    public static let javascript = Language(id: .javascript)
    public static let python = Language(id: .python)
    public static let shell = Language(id: .shell)
    public static let go = Language(id: .go)
    public static let rust = Language(id: .rust)
    public static let json = Language(id: .json)
    /// YAML and TOML.
    public static let yaml = Language(id: .yaml)
    public static let sql = Language(id: .sql)
    /// The common languages' keywords together, for code that names no language StarlingSyntax knows.
    public static let common = Language(id: .common)

    /// The language a code fence's tag or a file's extension names, in any case, or nil for one it doesn't know.
    public init?(named name: some StringProtocol) {
        // Each language's names, in the order of its ID, a group to a `|`.
        let names = "md markdown|swift|js javascript ts typescript jsx tsx mjs cjs|py python|sh bash zsh shell console|go|"
            + "rs rust|json|yaml yml toml|sql"
        guard let group = Words.group(of: name.lowercased(), in: names), let id = ID(rawValue: UInt8(group)) else { return nil }
        self.id = id
    }

    init(id: ID) {
        self.id = id
    }

    /// What highlighting needs of the language when it's code, or nil for Markdown.
    var grammar: Grammar? {
        id == .markdown ? nil : Grammar.all[Int(id.rawValue) - 1]
    }
}

/// Words in a string, a space between each and a `|` between groups of them, read without splitting the string up.
enum Words {
    /// The number of the group that has `word` in it, from 0.
    static func group(of word: String, in words: String) -> Int? {
        var group = 0
        var matched = 0
        var isMatching = true
        let word = Array(word.utf8)
        for byte in words.utf8 {
            if byte == 0x20 || byte == 0x7C {
                if isMatching, matched == word.count { return group }
                (matched, isMatching) = (0, true)
                if byte == 0x7C { group += 1 }
            } else {
                isMatching = isMatching && matched < word.count && word[matched] == byte
                matched += 1
            }
        }
        return isMatching && matched == word.count ? group : nil
    }

    /// Each word in `words`, a space between each.
    static func each(in words: String, _ body: (Substring.UTF8View) -> Void) {
        for word in words.split(separator: " ") { body(word.utf8) }
    }
}

/// A code language's keywords, the marks that start its comments and the quotes around its strings, all ASCII, so
/// they're read as bytes.
final class Grammar: Sendable {
    /// Each keyword's bytes packed into a number, in a table a word's number finds it in with a multiply and a few
    /// probes, so a word is looked up without making a string of it or hashing it as a set would.
    let keywords: [UInt128]
    private let mask: Int
    /// The marks that comment out the rest of a line, such as `//` or `#`.
    let lineComments: [[UInt8]]
    /// Whether `/*` starts a comment that runs to `*/`, across lines.
    let blockComments: Bool
    /// Whether a keyword counts in any case, as SQL's do.
    let ignoresCase: Bool
    /// What each byte may start, so most bytes are passed over at a glance.
    let starts: [Start]

    struct Start: OptionSet, Sendable {
        let rawValue: UInt8
        static let quote = Start(rawValue: 1), comment = Start(rawValue: 2), word = Start(rawValue: 4)
    }

    /// A grammar of `keywords` and the `lineComments` marks, each a space after the last, and `quotes`.
    init(_ keywords: String, lineComments: String, blockComments: Bool, quotes: String, ignoresCase: Bool = false) {
        var marks: [[UInt8]] = []
        Words.each(in: lineComments) { marks.append(Array($0)) }
        self.lineComments = marks
        self.blockComments = blockComments
        self.ignoresCase = ignoresCase
        // A table at least four times the keywords, so a probe rarely goes on past one.
        var count = 0
        Words.each(in: keywords) { _ in count += 1 }
        var size = 16
        while size < count * 4 { size *= 2 }
        var table = [UInt128](repeating: 0, count: size)
        Words.each(in: keywords) { keyword in
            guard let packed = Self.pack(keyword, lowercasing: ignoresCase) else { return }
            var slot = Self.slot(of: packed, mask: size - 1)
            while table[slot] != 0, table[slot] != packed { slot = (slot + 1) & (size - 1) }
            table[slot] = packed
        }
        self.keywords = table
        mask = size - 1
        var starts = [Start](repeating: [], count: 256)
        for quote in quotes.utf8 { starts[Int(quote)].insert(.quote) }
        for mark in marks { starts[Int(mark[0])].insert(.comment) }
        if blockComments { starts[0x2F].insert(.comment) }
        for byte in 0...255 where (byte | 0x20) >= 0x61 && (byte | 0x20) <= 0x7A || byte == 0x5F || byte >= 0x80 {
            starts[byte].insert(.word)
        }
        self.starts = starts
    }

    /// Whether the word packed as `word` is a keyword.
    func isKeyword(_ word: UInt128) -> Bool {
        var slot = Self.slot(of: word, mask: mask)
        while true {
            let entry = keywords[slot]
            if entry == word { return true }
            if entry == 0 { return false }
            slot = (slot + 1) & mask
        }
    }

    private static func slot(of word: UInt128, mask: Int) -> Int {
        let mixed = (UInt64(truncatingIfNeeded: word) ^ UInt64(truncatingIfNeeded: word >> 64)) &* 0x9E37_79B9_7F4A_7C15
        return Int(truncatingIfNeeded: mixed >> 40) & mask
    }

    /// A word's bytes packed into a number, the first in the lowest byte, or nil for a word longer than 16 bytes,
    /// which is no keyword. A word has no zero bytes, so words of different lengths pack differently.
    static func pack(_ bytes: some Collection<UInt8>, lowercasing: Bool) -> UInt128? {
        guard bytes.count <= 16 else { return nil }
        var low: UInt64 = 0, high: UInt64 = 0, shift: UInt64 = 0
        for byte in bytes {
            let byte = UInt64(lowercasing && byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte)
            if shift < 64 { low |= byte &<< shift } else { high |= byte &<< (shift - 64) }
            shift += 8
        }
        return UInt128(high) &<< 64 | UInt128(low)
    }

    /// Each code language's grammar, in the order of its ID after Markdown's.
    static let all: [Grammar] = {
        let swift = "actor as async await break case catch class continue default defer do else enum extension false "
            + "for func guard if import in init inout is let nil private protocol public return self Self static struct "
            + "switch throw throws true try var where while some any internal fileprivate"
        let javascript = "async await break case catch class const continue default delete do else export extends false "
            + "finally for from function if import in instanceof interface let new null return switch this throw true "
            + "try type typeof undefined var void while yield"
        let python = "and as assert async await break class continue def del elif else except False finally for from "
            + "if import in is lambda None not or pass raise return True try while with yield"
        return [
            Grammar(swift, lineComments: "//", blockComments: true, quotes: "\""),
            Grammar(javascript, lineComments: "//", blockComments: true, quotes: "\"'`"),
            Grammar(python, lineComments: "#", blockComments: false, quotes: "\"'"),
            Grammar("case do done elif else esac export fi for function if in local return then until while",
                    lineComments: "#", blockComments: false, quotes: "\"'"),
            Grammar("break case chan const continue default defer else false for func go if import interface map nil "
                    + "package range return select struct switch true type var",
                    lineComments: "//", blockComments: true, quotes: "\"`"),
            Grammar("as async await break const continue crate else enum false fn for if impl in let loop match mod move "
                    + "mut pub ref return self Self static struct trait true type use where while",
                    lineComments: "//", blockComments: true, quotes: "\""),
            Grammar("true false null", lineComments: "", blockComments: false, quotes: "\""),
            Grammar("true false null", lineComments: "#", blockComments: false, quotes: "\"'"),
            Grammar("select from where insert into values update set delete create table join left right inner on "
                    + "group by order limit and or not null",
                    lineComments: "--", blockComments: true, quotes: "'", ignoresCase: true),
            Grammar(swift + " " + javascript + " " + python, lineComments: "//", blockComments: true, quotes: "\"'"),
        ]
    }()
}
