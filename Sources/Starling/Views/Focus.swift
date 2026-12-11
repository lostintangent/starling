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

    /// Handles text pasted into the view, before the view inside takes it, as a file dropped on the terminal pastes
    /// its path. Text the action ignores goes on to the view inside, such as a text editor, and then its ancestors.
    public func onPaste(action: @escaping @MainActor (String) -> KeyPress.Result) -> some View {
        PasteHandler(action: action, content: self)
    }

    /// Follows a drag with the left button that starts on the view, as SwiftUI's drag gesture does. The view keeps the
    /// mouse from the press until the button comes up, wherever the pointer goes, as a pane's edge does while it's
    /// dragged. It lights under the pointer, as a button does, so `foregroundStyle(_:hovered:)` can show it's a handle.
    public func gesture(_ gesture: DragGesture) -> some View {
        DragHandler(gesture: gesture, content: self)
    }

    /// Runs `action` when the view is clicked.
    public func onTapGesture(perform action: @escaping @MainActor () -> Void) -> some View {
        TapHandler(action: action, content: self)
    }
}

/// A drag with the left button: `.gesture(DragGesture().onChanged { width = start + $0.translation.columns })`.
public struct DragGesture {
    /// Where a drag is, on the screen: where the button went down, and where the pointer is now.
    public struct Value: Hashable, Sendable {
        public let startLocation: Point
        public let location: Point

        /// How far the pointer has moved since the button went down.
        public var translation: Size {
            Size(columns: location.column - startLocation.column, rows: location.row - startLocation.row)
        }
    }

    var changed: (@MainActor (Value) -> Void)?
    var ended: (@MainActor (Value) -> Void)?

    public init() {}

    /// Runs `action` each time the pointer moves while the button is down.
    public func onChanged(_ action: @escaping @MainActor (Value) -> Void) -> DragGesture {
        var gesture = self
        gesture.changed = action
        return gesture
    }

    /// Runs `action` when the button comes up.
    public func onEnded(_ action: @escaping @MainActor (Value) -> Void) -> DragGesture {
        var gesture = self
        gesture.ended = action
        return gesture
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

/// A view that may take the keyboard.
@MainActor
protocol FocusTarget {
    /// The focus it's marked with, which views around it may share.
    var owner: ObjectIdentifier { get }
    var isFocused: Bool { get }
    /// Whether the view has the keyboard: it's focused, and so is every other focus's view around it.
    func hasKeyboard(in node: Node) -> Bool
    /// Gives the view the keyboard.
    func takeFocus()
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

struct Focused<Value: Hashable, Content: View>: View, Modifier, FocusTarget {
    let focus: Focus<Value>
    let value: Value
    let content: Content

    var owner: ObjectIdentifier { ObjectIdentifier(focus) }
    var isFocused: Bool { focus.current == value }

    func takeFocus() { focus.current = value }

    // Reading the focus while the node is evaluated tracks it, so the views inside learn when they gain or lose it.
    // The node keeps whether it was focused then.
    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        node.cache = isFocused
        collect(content, at: [], into: &children)
    }

    // The nearest `.focused` decides for the views inside, as a field's does inside its form. A view inside another
    // focus's view, as a form's row is inside the form the app focuses, has the keyboard only while that view does.
    func hasKeyboard(in node: Node) -> Bool {
        node.cache as? Bool == true && isHeld(by: node.inherited)
    }

    private func isHeld(by inherited: Inherited) -> Bool {
        guard let owner = inherited.focusOwner, owner != ObjectIdentifier(focus) else { return inherited.isFocusHeld }
        return inherited.isFocusHeld && inherited.hasFocus
    }

    func inherit(_ inherited: inout Inherited, from node: Node) {
        let isHeld = isHeld(by: node.inherited)
        inherited.hasFocus = node.cache as? Bool == true && isHeld
        inherited.isFocusHeld = isHeld
        inherited.focusOwner = ObjectIdentifier(focus)
    }

    func mount(_ node: Node, in tree: ViewTree) { tree.focusTargets.insert(node.id) }
    func unmount(_ node: Node, from tree: ViewTree) { tree.focusTargets.remove(node.id) }
}

struct KeyHandler<Content: View>: View, Modifier, InputHandler, Stateless {
    let action: @MainActor (Key) -> KeyPress.Result
    let content: Content

    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result { action(key) }
}

struct PasteHandler<Content: View>: View, Modifier, InputHandler, Stateless {
    let action: @MainActor (String) -> KeyPress.Result
    let content: Content

    func handle(paste text: String, node: Node, tree: ViewTree) -> KeyPress.Result { action(text) }
}

struct DragHandler<Content: View>: View, Modifier, InputHandler, Stateless {
    var lightsUnderPointer: Bool { true }
    let gesture: DragGesture
    let content: Content

    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        switch mouse.action {
        case .press(.left):
            tree.mouseCapture = (node.id, mouse.position)
        case .drag(.left):
            guard let start = tree.mouseCapture?.start else { return .ignored }
            gesture.changed?(DragGesture.Value(startLocation: start, location: mouse.position))
        case .release:
            guard let start = tree.mouseCapture?.start else { return .ignored }
            tree.mouseCapture = nil
            gesture.ended?(DragGesture.Value(startLocation: start, location: mouse.position))
        default:
            return .ignored
        }
        return .handled
    }
}

struct TapHandler<Content: View>: View, Modifier, InputHandler, Stateless {
    var isHitTestable: Bool { true }
    var lightsUnderPointer: Bool { true }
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

    /// Sends a key to the focused view, then its ancestors, until one handles it. A key unlights what the pointer
    /// lit, until the pointer moves again.
    package func handle(_ key: Key) -> Bool {
        Self.current = self
        hover(at: nil)
        if needsUpdate { update() }
        if let (node, menu) = openMenu { return menu.press(key, node: node, tree: self) }
        return route { $0.handle(key, node: $1, tree: self) }
    }

    /// Sends pasted text to the focused view, then its ancestors.
    package func handle(paste text: String) -> Bool {
        Self.current = self
        if needsUpdate { update() }
        return route { $0.handle(paste: text, node: $1, tree: self) }
    }

    /// Sends the mouse to the topmost view under it, then its ancestors, or while a drag holds it, to the view the
    /// drag started on. A click on a control, a text editor or a list, first gives it the keyboard, as a click on a
    /// field does in SwiftUI. A click on what a drawer or `.dimmed` dims goes to them.
    package func handle(_ mouse: Mouse) -> Bool {
        Self.current = self
        if needsUpdate { update() }
        if let capture = mouseCapture {
            guard let node = nodes[capture.node], let handler = node.view as? any InputHandler else {
                mouseCapture = nil
                return false
            }
            return handler.handle(mouse, node: node, tree: self) == .handled
        }
        switch mouse.action {
        case .move: return hover(at: mouse.position)
        case .scroll:
            // The wheel waits while a menu is open, as on the Mac, so a menu never leaves what it's for.
            if openMenu != nil { return true }
            needsHoverAgain = true
        default: hover(at: mouse.position)
        }
        let hit = node(at: mouse.position)
        if case .press(let button) = mouse.action {
            // A press on an open menu is the menu's alone. One outside closes it and, as on the Mac, a left-click goes
            // no further, but to a text editor or what opens another menu, while a right-click goes on to open the
            // menu it lands on.
            if isOnMenu(mouse.position) { return bubble(from: hit) { $0.handle(mouse, node: $1, tree: self) } }
            if closeMenus(), button != .right, !takesPressPastPopover(hit, at: mouse.position) { return true }
        }
        if case .press = mouse.action, dismissPopovers(for: mouse), !takesPressPastPopover(hit, at: mouse.position) {
            return true
        }
        if mouse.action == .press(.left), let hit, !hit.inherited.isInert { focusControl(around: hit) }
        return bubble(from: hit) { $0.handle(mouse, node: $1, tree: self) }
    }

    /// Gives a click on what `node` dims to the text editor under it, if there is one, as though nothing dimmed it, so
    /// the click that closes a drawer or a panel also puts you in the field it lands on.
    func passClickToField(_ mouse: Mouse, in node: Node) {
        guard mouse.action == .press(.left), let field = self.node(at: mouse.position, in: node, throughInert: true),
              let editor = field.view as? TextEditor else { return }
        focusControl(around: field)
        _ = editor.handle(mouse, node: field, tree: self)
    }

    /// Gives the keyboard to the control `node` is in, if it's in one: each `.focused` around the control takes its
    /// value, and where two share a focus, the nearer one's.
    private func focusControl(around node: Node) {
        var control: Node? = node
        while let next = control, !controls.contains(next.id) { control = next.parent }
        var owners = Set<ObjectIdentifier>()
        while let next = control {
            if let target = next.view as? any FocusTarget, owners.insert(target.owner).inserted, !target.isFocused {
                target.takeFocus()
            }
            control = next.parent
        }
    }

    private func bubble(from node: Node?, _ handle: (any InputHandler, Node) -> KeyPress.Result) -> Bool {
        var current = node
        while let next = current {
            if let handler = next.view as? any InputHandler, handle(handler, next) == .handled { return true }
            current = next.parent
        }
        return false
    }

    /// Sends input to the focused view, or the root when none is: first down to the controls inside it, its text
    /// editors and selecting lists in order, as SwiftUI gives a focused row's field the keys, or else through the
    /// views it wraps one inside another, outermost first, so a handler between `.focused` and a control sees a key
    /// before the control does, then up through its ancestors. A background, an overlay or a popover wraps its
    /// content, which is its first.
    private func route(_ handle: (any InputHandler, Node) -> KeyPress.Result) -> Bool {
        // The deepest view that has the keyboard.
        var focused: Node?
        for id in focusTargets {
            guard let node = nodes[id], node.depth > focused?.depth ?? -1,
                  (node.view as? any FocusTarget)?.hasKeyboard(in: node) ?? false else { continue }
            focused = node
        }
        guard let target = focused ?? root else { return false }
        var path = controlPaths(from: target)
        if path.isEmpty {
            var node: Node? = target
            while let next = node {
                path.append(next)
                // Through its one child, or the one content child of an overlay or a popover.
                var content: Node?, contents = 0
                for child in next.children where child.identity.first == .first {
                    content = child
                    contents += 1
                }
                node = next.children.count == 1 ? next.children[0] : contents == 1 ? content : nil
            }
        }
        for node in path {
            if let handler = node.view as? any InputHandler, handle(handler, node) == .handled { return true }
        }
        return bubble(from: target.parent, handle)
    }

    /// The views from `target` down to each control inside it, each view once, leaving out controls another
    /// `.focused` holds. The control mounted first comes first, as a form's first field.
    private func controlPaths(from target: Node) -> [Node] {
        var paths: [Node] = [], visited = Set<ObjectIdentifier>()
        for id in controls.count > 1 ? controls.sorted() : Array(controls) {
            guard let control = nodes[id] else { continue }
            var path = [control], node = control.parent
            while let next = node, next !== target, !(next.view is any FocusTarget) {
                path.append(next)
                node = next.parent
            }
            guard node === target else { continue }
            if visited.insert(ObjectIdentifier(target)).inserted { paths.append(target) }
            for node in path.reversed() where visited.insert(ObjectIdentifier(node)).inserted { paths.append(node) }
        }
        return paths
    }

    /// The topmost view at `point` on screen, over everything floating first.
    func node(at point: Point) -> Node? {
        floatingNodes.reversed().lazy.compactMap { self.node(at: point, in: $0) }.first ?? node(at: point, in: root)
    }

    /// The topmost view at `point` that the mouse stops at, or nil when only empty space is there, which lets the
    /// mouse through to what's under it.
    func node(at point: Point, in node: Node, throughInert: Bool = false) -> Node? {
        guard node.frame.contains(point) else { return nil }
        // What a drawer dims takes no clicks of its own, so they go to the drawer.
        if node.inherited.isInert, !throughInert { return node }
        for child in node.children.reversed() where !child.isFloating {
            if let hit = self.node(at: point, in: child, throughInert: throughInert) { return hit }
        }
        return node.primitive?.isHitTestable ?? false ? node : nil
    }
}
