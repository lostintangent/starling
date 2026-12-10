/// What the mouse did, where, and with which modifiers. An app hears it through views, and a test names its wheel's
/// `Direction`.
public struct Mouse: Hashable, Sendable {
    package var action: Action
    package var position: Point
    package var modifiers: Key.Modifiers

    package init(_ action: Action, at position: Point, modifiers: Key.Modifiers = []) {
        self.action = action
        self.position = position
        self.modifiers = modifiers
    }

    package enum Action: Hashable, Sendable {
        case press(Button)
        case release(Button)
        /// A move with a button held.
        case drag(Button)
        /// A move with no button held, which terminals report only when asked for every motion.
        case move
        case scroll(Direction)
    }

    package enum Button: Hashable, Sendable {
        case left, middle, right
        /// A button a terminal doesn't name, such as one released in the legacy encoding.
        case other(Int)
    }

    public enum Direction: Hashable, Sendable {
        case up, down, left, right
    }
}
