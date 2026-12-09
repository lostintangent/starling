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

struct ChangeHandler<Value: Equatable, Content: View>: View, Modifier {
    let value: Value
    let initial: Bool
    let action: @MainActor (Value, Value) -> Void
    let content: Content

    func children(of node: Node, into children: inout [ChildView]) {
        if let seen = node.cache as? ChangeState<Value> {
            if seen.value != value {
                let (old, new, action) = (seen.value, value, action)
                ViewTree.current?.afterUpdate.append { action(old, new) }
                seen.value = value
            }
        } else {
            node.cache = ChangeState(value: value)
            if initial {
                let (value, action) = (value, action)
                ViewTree.current?.afterUpdate.append { action(value, value) }
            }
        }
        collect(content, at: [], into: &children)
    }
}

/// The value a change handler last saw.
final class ChangeState<Value> {
    var value: Value
    init(value: Value) { self.value = value }
}
