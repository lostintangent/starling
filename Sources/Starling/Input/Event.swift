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
    /// The terminal's own foreground and background, asked again when it may have changed them: when its window
    /// regains focus and when it switches schemes. Either is nil when it doesn't say.
    case colors(foreground: Color?, background: Color?)
    /// The app is back from the shell, on a screen the shell may have drawn over, so the next frame draws whole.
    case resume
    /// What the terminal can do changed. Inside tmux, it's what tmux says of the terminal it draws for, soon after
    /// launch and whenever a client on another terminal may have taken over.
    case capabilities(Capabilities)
}

/// Whether a terminal's colors are light on dark or dark on light.
public enum ColorScheme: Hashable, Sendable {
    case dark, light

    /// Light or dark as a background is: light when it's lighter than middle gray.
    public init(background: Color) {
        guard case .rgb(let red, let green, let blue) = background else {
            self = .dark
            return
        }
        // Rec. 709's weights, on the gamma-encoded channels, which is enough to tell light from dark.
        let lightness = 0.2126 * Double(red) + 0.7152 * Double(green) + 0.0722 * Double(blue)
        self = lightness > 127.5 ? .light : .dark
    }
}
