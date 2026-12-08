/// What a terminal tells its app.
public enum Event: Hashable, Sendable {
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
    /// The app is back from the shell, on a screen the shell may have drawn over, so the next frame draws whole.
    case resume
}

/// Whether a terminal's colors are light on dark or dark on light.
public enum ColorScheme: Hashable, Sendable {
    case dark, light
}
