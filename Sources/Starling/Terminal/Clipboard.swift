/// Copying text to the clipboard of the person at the terminal, wherever they are. On their own Mac it's `pbcopy`,
/// which every terminal shares. Over SSH it's OSC 52, which their terminal reads, through tmux's own buffer when
/// tmux is in between, since tmux keeps an app's OSC 52 to itself unless told otherwise.
enum Clipboard {
    /// How to copy for a terminal with `environment`, for text that `write` would send it.
    static func copy(_ text: String, environment: [String: String], write: ([UInt8]) -> Void) {
        let isRemote = environment["SSH_CONNECTION"] != nil || environment["SSH_TTY"] != nil
        if !isRemote {
            Subprocess.run(["pbcopy"], input: Array(text.utf8))
        } else if environment["TMUX"] != nil {
            Subprocess.run(["tmux", "load-buffer", "-w", "-"], input: Array(text.utf8))
        } else {
            write(sequence(for: text))
        }
    }

    /// OSC 52 setting the clipboard to `text`.
    static func sequence(for text: String) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.append("\u{1b}]52;c;")
        bytes.append(contentsOf: Base64.encode(Array(text.utf8)))
        bytes.append("\u{1b}\\")
        return bytes
    }
}
