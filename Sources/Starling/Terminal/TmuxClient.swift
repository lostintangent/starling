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

    public init(terminal: String, features: Set<String> = [], passesThrough: Bool = false) {
        self.terminal = terminal
        self.features = features
        self.passesThrough = passesThrough
    }

    /// Whether the terminal draws kitty's Unicode placeholders through tmux: Ghostty or kitty, which tmux gives
    /// truecolor so a placeholder's ink keeps its image's id, with every passthrough allowed.
    var drawsPlaceholders: Bool {
        let name = terminal.lowercased()
        return passesThrough && features.contains("RGB") && (name.hasPrefix("ghostty") || name.hasPrefix("kitty"))
    }

    /// What Starling asks tmux: the client's terminal, its features and the pane's `allow-passthrough`.
    static let format = "#{client_termtype}\t#{client_termfeatures}\t#{allow-passthrough}"

    /// Reads tmux's answer to `format`, or nil when no client is attached.
    init?(answer: String) {
        let fields = answer.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 3, !fields[0].isEmpty else { return nil }
        self.init(terminal: String(fields[0]), features: Set(fields[1].split(separator: ",").map(String.init)),
                  passesThrough: fields[2] == "all")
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
