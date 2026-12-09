import Observation

/// Which view has the keyboard, as app state: `.composer`, `.transcript` or whatever the app names. A view takes the
/// keyboard when `current` equals the value it's `.focused` with, and keys go to it before its ancestors.
@Observable
@MainActor
public final class Focus<Value: Hashable> {
    public var current: Value?

    public init(_ current: Value? = nil) {
        self.current = current
    }
}

extension View {
    /// Gives this view the keyboard while `focus` is `value`.
    public func focused<Value>(_ focus: Focus<Value>, equals value: Value) -> some View {
        Focused(focus: focus, value: value, content: self)
    }

    /// Handles one key, before the view's ancestors see it.
    public func onKeyPress(_ key: Key, action: @escaping @MainActor () -> KeyPress.Result) -> some View {
        KeyHandler(action: { $0 == key ? action() : .ignored }, content: self)
    }

    /// Handles any key, before the view's ancestors see it.
    public func onKeyPress(action: @escaping @MainActor (Key) -> KeyPress.Result) -> some View {
        KeyHandler(action: action, content: self)
    }

    /// Runs `action` when the view is clicked.
    public func onTapGesture(perform action: @escaping @MainActor () -> Void) -> some View {
        TapHandler(action: action, content: self)
    }
}

/// What handling a key press came to.
public enum KeyPress {
    public enum Result: Hashable, Sendable {
        /// The key did something, so no ancestor sees it.
        case handled
        /// The key goes on to the view's ancestors.
        case ignored
    }
}

/// Whether a `.focused` view had the keyboard when it was last evaluated.
final class FocusState {
    let isFocused: Bool
    init(isFocused: Bool) { self.isFocused = isFocused }
}

/// A view that may take the keyboard.
@MainActor
protocol FocusTarget {
    var isFocused: Bool { get }
}

/// A view that handles keys, pastes or the mouse, as the tree routes them.
@MainActor
protocol InputHandler {
    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result
    func handle(paste text: String, node: Node, tree: ViewTree) -> KeyPress.Result
    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result
}

extension InputHandler {
    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result { .ignored }
    func handle(paste text: String, node: Node, tree: ViewTree) -> KeyPress.Result { .ignored }
    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result { .ignored }
}

/// A modifier that passes layout and drawing straight to its content.
@MainActor
protocol TransparentModifier: Primitive {
    associatedtype Content: View
    var content: Content { get }
}

extension TransparentModifier {
    func children(into children: inout [ChildView]) { collect(content, at: [], into: &children) }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        node.contentSize(for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) { node.placeContent(in: bounds, tree: tree) }
    func drawsDifferently(from old: any View) -> Bool { false }
}

struct Focused<Value: Hashable, Content: View>: View, TransparentModifier, FocusTarget {
    let focus: Focus<Value>
    let value: Value
    let content: Content

    var isFocused: Bool { focus.current == value }

    // Reading the focus while the node is evaluated tracks it, so the views inside learn when they gain or lose it.
    func children(of node: Node, into children: inout [ChildView]) {
        node.cache = FocusState(isFocused: isFocused)
        collect(content, at: [], into: &children)
    }

    func inherit(_ inherited: inout Inherited, from node: Node) {
        if (node.cache as? FocusState)?.isFocused == true { inherited.hasFocus = true }
    }

    func mount(_ node: Node, in tree: ViewTree) { tree.focusTargets.insert(node.id) }
    func unmount(_ node: Node, from tree: ViewTree) { tree.focusTargets.remove(node.id) }
}

struct KeyHandler<Content: View>: View, TransparentModifier, InputHandler {
    let action: @MainActor (Key) -> KeyPress.Result
    let content: Content

    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result { action(key) }
}

struct TapHandler<Content: View>: View, TransparentModifier, InputHandler {
    var isHitTestable: Bool { true }
    let action: @MainActor () -> Void
    let content: Content

    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard mouse.action == .press(.left) else { return .ignored }
        action()
        return .handled
    }
}

extension ViewTree {
    // Each input first brings the views up to date with what the one before it changed, so a key that opens a field
    // and moves focus into it sends the keys after it, read in the same burst, to that field.

    /// Sends a key to the focused view, then its ancestors, until one handles it.
    package func handle(_ key: Key) -> Bool {
        if needsUpdate { update() }
        return route { $0.handle(key, node: $1, tree: self) }
    }

    /// Sends pasted text to the focused view, then its ancestors.
    package func handle(paste text: String) -> Bool {
        if needsUpdate { update() }
        return route { $0.handle(paste: text, node: $1, tree: self) }
    }

    /// Sends the mouse to the topmost view under it, then its ancestors.
    package func handle(_ mouse: Mouse) -> Bool {
        if needsUpdate { update() }
        let floating = floatingNodes.reversed().lazy.compactMap { self.node(at: mouse.position, in: $0) }.first
        return bubble(from: floating ?? node(at: mouse.position, in: root)) { $0.handle(mouse, node: $1, tree: self) }
    }

    private func bubble(from node: Node?, _ handle: (any InputHandler, Node) -> KeyPress.Result) -> Bool {
        var current = node
        while let next = current {
            if let handler = next.view as? any InputHandler, handle(handler, next) == .handled { return true }
            current = next.parent
        }
        return false
    }

    /// Sends input to the focused view: first down through the views it wraps one inside another, outermost first,
    /// so a handler between `.focused` and a text editor sees a key before the editor does, then up through its
    /// ancestors.
    private func route(_ handle: (any InputHandler, Node) -> KeyPress.Result) -> Bool {
        let focused = focusTargets.compactMap { nodes[$0] }
            .filter { ($0.view as? any FocusTarget)?.isFocused ?? false }
            .max { $0.depth < $1.depth }
        guard let target = focused ?? root else { return false }
        var node: Node? = target
        while let next = node {
            if let handler = next.view as? any InputHandler, handle(handler, next) == .handled { return true }
            node = next.children.count == 1 ? next.children[0] : nil
        }
        return bubble(from: target.parent, handle)
    }

    /// The topmost view at `point` that the mouse stops at, or nil when only empty space is there, which lets the
    /// mouse through to what's under it.
    private func node(at point: Point, in node: Node) -> Node? {
        guard node.frame.contains(point) else { return nil }
        // What a drawer dims takes no clicks of its own, so they go to the drawer.
        if node.inherited.isInert { return node }
        for child in node.children.reversed() where !child.isFloating {
            if let hit = self.node(at: point, in: child) { return hit }
        }
        return node.primitive?.isHitTestable ?? false ? node : nil
    }
}
