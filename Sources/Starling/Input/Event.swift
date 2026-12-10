/// What a terminal tells its app.
enum Event: Hashable, Sendable {
    case key(Key)
    case mouse(Mouse)
    /// Text pasted all at once, which bracketed paste sets apart from typing. It's exactly what the terminal sent,
    /// controls and all.
    case paste(String)
    /// Whether the terminal's window has focus.
    case focus(Bool)
    /// The terminal's new size.
    case resize(Size)
    /// The terminal switched between light and dark.
    case colorScheme(ColorScheme)
    /// The terminal's own foreground and background, asked again when it may have changed them: when its window
    /// regains focus and when it switches schemes. Either is nil when it doesn't say.
    case colors(foreground: Color?, background: Color?)
    /// The app is back from the shell, on a screen the shell may have drawn over, so the next frame draws whole.
    case resume
    /// The process was asked to end, by SIGTERM or by SIGHUP as a terminal's closing window sends it, so the app ends
    /// and can finish what it's doing within a second.
    case terminate
    /// What the terminal can do changed. Inside tmux, it's what tmux says of the terminal it draws for, soon after
    /// launch and whenever a client on another terminal may have taken over.
    case capabilities(Capabilities)

    /// Whether a person did it: typed, pasted, used the mouse or resized the window.
    var isInput: Bool {
        switch self {
        case .key, .mouse, .paste, .resize: true
        case .focus, .colorScheme, .colors, .resume, .terminate, .capabilities: false
        }
    }
}
