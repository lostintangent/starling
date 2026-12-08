/// A key pressed with its modifiers, as the terminal reports it.
public struct Key: Hashable, Sendable {
    public var code: Code
    public var modifiers: Modifiers

    public init(_ code: Code, _ modifiers: Modifiers = []) {
        self.code = code
        self.modifiers = modifiers
    }

    /// A character key, such as `Key("k", .control)`. A letter pressed with Control or Alt is lowercase, whether or
    /// not Shift is down too.
    public init(_ character: Character, _ modifiers: Modifiers = []) {
        self.init(.character(character), modifiers)
    }

    public enum Code: Hashable, Sendable {
        case character(Character)
        case enter, tab, backspace, escape
        case up, down, left, right
        case home, end, pageUp, pageDown, insert, delete
        /// F1 to F35.
        case function(Int)
    }

    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: UInt8

        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let shift = Modifiers(rawValue: 1 << 0)
        /// Alt, or Option on a Mac keyboard.
        public static let alt = Modifiers(rawValue: 1 << 1)
        public static let control = Modifiers(rawValue: 1 << 2)
        /// Super, or Command on a Mac keyboard, which only the kitty keyboard protocol reports.
        public static let `super` = Modifiers(rawValue: 1 << 3)

        /// The modifiers a terminal encodes as one more than a bit field: Shift, Alt, Control, Super, then Hyper,
        /// Meta, Caps Lock and Num Lock, which Starling ignores.
        init(encoded value: Int) {
            self.init(rawValue: UInt8(truncatingIfNeeded: max(0, value - 1) & 0x0f))
        }
    }
}
