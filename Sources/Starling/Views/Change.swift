extension View {
    /// Runs `action` with the old value and the new when `value` changes, once the frame that saw it is up to date,
    /// as SwiftUI's does, and with `initial`, once when the view first appears too. What it changes draws next.
    public func onChange<Value: Equatable>(of value: Value, initial: Bool = false,
                                           _ action: @escaping @MainActor (Value, Value) -> Void) -> some View {
        ChangeHandler(value: value, initial: initial, action: action, content: self)
    }

    /// Runs `action` when `value` changes, and with `initial`, once when the view first appears too.
    public func onChange<Value: Equatable>(of value: Value, initial: Bool = false,
                                           _ action: @escaping @MainActor () -> Void) -> some View {
        ChangeHandler(value: value, initial: initial, action: { _, _ in action() }, content: self)
    }
}

struct ChangeHandler<Value: Equatable, Content: View>: View, Modifier, Stateless {
    let value: Value
    let initial: Bool
    let action: @MainActor (Value, Value) -> Void
    let content: Content

    // The node keeps the value it last saw, boxed so that a nil it saw still counts.
    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        if node.cache == nil {
            node.cache = value as Any
            if initial {
                let (value, action) = (value, action)
                tree.afterUpdate.append { action(value, value) }
            }
        } else if let seen = node.cache as? Value, seen != value {
            let (old, new, action) = (seen, value, action)
            tree.afterUpdate.append { action(old, new) }
            node.cache = value as Any
        }
        collect(content, at: [], into: &children)
    }
}
