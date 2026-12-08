/// What the mouse did, where, and with which modifiers.
public struct Mouse: Hashable, Sendable {
    public var action: Action
    public var position: Point
    public var modifiers: Key.Modifiers

    public init(_ action: Action, at position: Point, modifiers: Key.Modifiers = []) {
        self.action = action
        self.position = position
        self.modifiers = modifiers
    }

    public enum Action: Hashable, Sendable {
        case press(Button)
        case release(Button)
        /// A move with a button held.
        case drag(Button)
        /// A move with no button held, which terminals report only when asked for every motion.
        case move
        case scroll(Direction)
    }

    public enum Button: Hashable, Sendable {
        case left, middle, right
        /// A button a terminal doesn't name, such as one released in the legacy encoding.
        case other(Int)
    }

    public enum Direction: Hashable, Sendable {
        case up, down, left, right
    }
}
