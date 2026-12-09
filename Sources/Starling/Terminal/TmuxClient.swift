import Darwin

/// The terminal outside tmux, as tmux knows the client it draws for. Inside tmux, Starling asks tmux about that
/// terminal rather than probing it, since tmux answers the probe itself and keeps to itself the terminal's answers
/// to queries passed through it.
public struct TmuxClient: Hashable, Sendable {
    /// Its name and version, such as "ghostty 1.4.0", as tmux learned it with XTVERSION.
    public var terminal: String
    /// What tmux knows the terminal does, such as RGB for truecolor.
    public var features: Set<String>
    /// Whether tmux passes escape sequences through to the terminal from the pane even while it's hidden:
    /// `allow-passthrough` set to `all`. With `on`, tmux drops what a hidden pane sends, an image among it.
    public var passesThrough: Bool
    /// The keys tmux takes as its prefix, its `prefix` and `prefix2`, which reach the app only pressed twice, as
    /// tmux's `send-prefix` binding passes them on.
    public var prefixes: Set<Key>

    public init(terminal: String, features: Set<String> = [], passesThrough: Bool = false, prefixes: Set<Key> = []) {
        self.terminal = terminal
        self.features = features
        self.passesThrough = passesThrough
        self.prefixes = prefixes
    }

    /// Whether the terminal draws kitty's Unicode placeholders through tmux: Ghostty or kitty, which tmux gives
    /// truecolor so a placeholder's ink keeps its image's id, with every passthrough allowed.
    var drawsPlaceholders: Bool {
        let name = terminal.lowercased()
        return passesThrough && features.contains("RGB") && (name.hasPrefix("ghostty") || name.hasPrefix("kitty"))
    }

    /// What Starling asks tmux: the client's terminal, its features, the pane's `allow-passthrough` and the prefixes.
    static let format = "#{client_termtype}\t#{client_termfeatures}\t#{allow-passthrough}\t#{prefix}\t#{prefix2}"

    /// Reads tmux's answer to `format`, or nil when no client is attached.
    init?(answer: String) {
        let fields = answer.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 5, !fields[0].isEmpty else { return nil }
        self.init(terminal: String(fields[0]), features: Set(fields[1].split(separator: ",").map(String.init)),
                  passesThrough: fields[2] == "all", prefixes: Set(fields[3...].compactMap(Key.init(tmux:))))
    }

    /// Asks the tmux this process runs in about the terminal it draws for. Nil outside tmux, or when tmux doesn't
    /// answer within a moment.
    static func ask(environment: [String: String]) -> TmuxClient? {
        guard environment["TMUX"] != nil else { return nil }
        var arguments = ["tmux", "display-message", "-p"]
        if let pane = environment["TMUX_PANE"] { arguments += ["-t", pane] }
        arguments.append(format)
        return Subprocess.run(arguments).flatMap { TmuxClient(answer: $0) }
    }

    /// A command in tmux's passthrough: with each Esc doubled, which tmux hands to the terminal outside it.
    static func passthrough(_ command: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.append("\u{1b}Ptmux;")
        for byte in command {
            if byte == 0x1b { bytes.append(0x1b) }
            bytes.append(byte)
        }
        bytes.append("\u{1b}\\")
        return bytes
    }
}

extension Key {
    /// A key as tmux names it, such as `C-b`, `M-Space` or `F12`, or nil for `None` or a key Starling doesn't have.
    init?(tmux name: Substring) {
        var name = name, modifiers: Modifiers = []
        // Modifiers come first, as in C-M-a.
        while name.count > 2, name.dropFirst().hasPrefix("-"),
              let modifier = ["C": Modifiers.control, "M": .alt, "S": .shift][String(name.prefix(1))] {
            modifiers.insert(modifier)
            name = name.dropFirst(2)
        }
        let code: Code? = switch name {
        case "Space": .character(" ")
        case "Enter": .enter
        case "Tab": .tab
        case "BSpace": .backspace
        case "Escape": .escape
        case "Up": .up
        case "Down": .down
        case "Left": .left
        case "Right": .right
        case "Home": .home
        case "End": .end
        case "PPage", "PageUp", "PgUp": .pageUp
        case "NPage", "PageDown", "PgDn": .pageDown
        case "IC", "Insert": .insert
        case "DC", "Delete": .delete
        default:
            if name.count == 1, let character = name.first {
                // A letter with Control or Alt is lowercase, as Starling reads one.
                .character(modifiers.isDisjoint(with: [.control, .alt]) ? character : Character(character.lowercased()))
            } else if name.hasPrefix("F"), let number = Int(name.dropFirst()), (1...35).contains(number) {
                .function(number)
            } else {
                nil
            }
        }
        guard let code else { return nil }
        self.init(code, modifiers)
    }
}
