/// Light highlighting for code blocks, as the design asks: keywords in bold, strings in the string color, and comments
/// in the secondary ink. It reads one character at a time with the keywords and comment marks of the language a block
/// names, or of the common languages when it names none it knows.
@MainActor
enum CodeHighlighting {
    static func text(_ code: String, language: String, style: MarkdownStyle) -> Text {
        let grammar = Grammar(language)
        var runs: [Text.Run] = []
        func add(_ text: Substring, _ emphasis: Emphasis = Emphasis()) {
            guard !text.isEmpty else { return }
            if let last = runs.last, last.emphasis == emphasis {
                runs[runs.count - 1].string += text
            } else {
                runs.append(Text.Run(string: String(text), emphasis: emphasis))
            }
        }
        let comment = Emphasis(foreground: style.secondary)
        let string = Emphasis(foreground: style.string)
        var keyword = Emphasis()
        keyword.fill(.bold, true)
        var index = code.startIndex
        while index < code.endIndex {
            let rest = code[index...]
            if grammar.lineComments.contains(where: { rest.hasPrefix($0) }) {
                let end = rest.firstIndex(of: "\n") ?? code.endIndex
                add(code[index..<end], comment)
                index = end
            } else if grammar.blockComments, rest.hasPrefix("/*") {
                var end = code.index(index, offsetBy: 2)
                while end < code.endIndex, !code[end...].hasPrefix("*/") { end = code.index(after: end) }
                end = end < code.endIndex ? code.index(end, offsetBy: 2) : end
                add(code[index..<end], comment)
                index = end
            } else if let quote = rest.first, grammar.quotes.contains(quote) {
                // A string runs to its closing quote, past escaped ones, or to the end of its line.
                var end = code.index(after: index)
                while end < code.endIndex, code[end] != quote, code[end] != "\n" {
                    if code[end] == "\\" { end = code.index(after: end) }
                    if end < code.endIndex { end = code.index(after: end) }
                }
                if end < code.endIndex, code[end] == quote { end = code.index(after: end) }
                add(code[index..<end], string)
                index = end
            } else if let first = rest.first, first.isLetter || first == "_" {
                let end = rest.firstIndex { !($0.isLetter || $0.isNumber || $0 == "_") } ?? code.endIndex
                let word = code[index..<end]
                add(word, grammar.keywords.contains(String(word)) ? keyword : Emphasis())
                index = end
            } else {
                let end = rest.dropFirst().firstIndex { $0.isLetter || $0 == "_" || grammar.quotes.contains($0)
                    || $0 == "/" || $0 == "#" || $0 == "-" } ?? code.endIndex
                add(code[index..<end])
                index = end
            }
        }
        var text = Text("")
        text.runs = runs.isEmpty ? [Text.Run(string: "")] : runs
        return text
    }

    /// What highlighting needs of a language.
    struct Grammar {
        var keywords: Set<String>
        var lineComments: [String]
        var blockComments: Bool
        var quotes: Set<Character>

        init(_ language: String) {
            switch language.lowercased() {
            case "swift":
                self.init(Self.swift, lineComments: ["//"], blockComments: true, quotes: ["\""])
            case "js", "javascript", "ts", "typescript", "jsx", "tsx":
                self.init(Self.javascript, lineComments: ["//"], blockComments: true, quotes: ["\"", "'", "`"])
            case "py", "python":
                self.init(Self.python, lineComments: ["#"], blockComments: false, quotes: ["\"", "'"])
            case "sh", "bash", "zsh", "shell", "console":
                self.init(Self.shell, lineComments: ["#"], blockComments: false, quotes: ["\"", "'"])
            case "go":
                self.init(Self.go, lineComments: ["//"], blockComments: true, quotes: ["\"", "`"])
            case "rust", "rs":
                self.init(Self.rust, lineComments: ["//"], blockComments: true, quotes: ["\""])
            case "json":
                self.init(["true", "false", "null"], lineComments: [], blockComments: false, quotes: ["\""])
            case "yaml", "yml", "toml":
                self.init(["true", "false", "null"], lineComments: ["#"], blockComments: false, quotes: ["\"", "'"])
            case "sql":
                self.init(Self.sql, lineComments: ["--"], blockComments: true, quotes: ["'"])
            default:
                self.init(Self.swift.union(Self.javascript).union(Self.python), lineComments: ["//"],
                          blockComments: true, quotes: ["\"", "'"])
            }
        }

        init(_ keywords: Set<String>, lineComments: [String], blockComments: Bool, quotes: Set<Character>) {
            self.keywords = keywords
            self.lineComments = lineComments
            self.blockComments = blockComments
            self.quotes = quotes
        }

        static let swift: Set<String> = [
            "actor", "as", "async", "await", "break", "case", "catch", "class", "continue", "default", "defer", "do",
            "else", "enum", "extension", "false", "for", "func", "guard", "if", "import", "in", "init", "inout", "is",
            "let", "nil", "private", "protocol", "public", "return", "self", "Self", "static", "struct", "switch",
            "throw", "throws", "true", "try", "var", "where", "while", "some", "any", "internal", "fileprivate",
        ]
        static let javascript: Set<String> = [
            "async", "await", "break", "case", "catch", "class", "const", "continue", "default", "delete", "do",
            "else", "export", "extends", "false", "finally", "for", "from", "function", "if", "import", "in",
            "instanceof", "interface", "let", "new", "null", "return", "switch", "this", "throw", "true", "try",
            "type", "typeof", "undefined", "var", "void", "while", "yield",
        ]
        static let python: Set<String> = [
            "and", "as", "assert", "async", "await", "break", "class", "continue", "def", "del", "elif", "else",
            "except", "False", "finally", "for", "from", "if", "import", "in", "is", "lambda", "None", "not", "or",
            "pass", "raise", "return", "True", "try", "while", "with", "yield",
        ]
        static let shell: Set<String> = [
            "case", "do", "done", "elif", "else", "esac", "export", "fi", "for", "function", "if", "in", "local",
            "return", "then", "until", "while",
        ]
        static let go: Set<String> = [
            "break", "case", "chan", "const", "continue", "default", "defer", "else", "false", "for", "func", "go",
            "if", "import", "interface", "map", "nil", "package", "range", "return", "select", "struct", "switch",
            "true", "type", "var",
        ]
        static let rust: Set<String> = [
            "as", "async", "await", "break", "const", "continue", "crate", "else", "enum", "false", "fn", "for", "if",
            "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub", "ref", "return", "self", "Self",
            "static", "struct", "trait", "true", "type", "use", "where", "while",
        ]
        static let sql: Set<String> = [
            "select", "from", "where", "insert", "into", "values", "update", "set", "delete", "create", "table",
            "join", "left", "right", "inner", "on", "group", "by", "order", "limit", "and", "or", "not", "null",
            "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "TABLE",
            "JOIN", "LEFT", "RIGHT", "INNER", "ON", "GROUP", "BY", "ORDER", "LIMIT", "AND", "OR", "NOT", "NULL",
        ]
    }
}
