/// What a terminal answers to Starling's queries. The terminal reads them into its capabilities, and they never
/// reach the app.
enum Reply: Hashable, Sendable {
    /// DA1's attributes, the answer to the query the probe ends with.
    case deviceAttributes([Int])
    /// DECRPM's setting for a mode: 0 when the terminal doesn't know it, 1 or 3 when it's set, 2 or 4 when it's
    /// reset.
    case mode(Int, setting: Int)
    /// The kitty keyboard protocol's flags.
    case keyboardFlags(Int)
    /// The kitty graphics protocol's answer: the keys before its message, such as `i=31`, or a feature query's
    /// `e=T` and `U=1`, and whether the message is OK.
    case graphics(keys: [String: String], ok: Bool)
    /// XTVERSION's name and version, such as "ghostty 1.2.3".
    case version(String)
    /// OSC 10's foreground or OSC 11's background.
    case color(slot: Int, Color)
    /// A cell's size in pixels, the answer to `CSI 16 t`, as a width and a height.
    case cellPixels(Size)
}

/// What a terminal sends: an event for the app, or a reply for the terminal.
enum Input: Hashable, Sendable {
    case event(Event)
    case reply(Reply)
}
