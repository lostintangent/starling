extension View {
    /// Dims the view to 45% of its color while `isDimmed`, as under a panel that floats over it, over 120 ms or at
    /// once under reduced motion. What's dimmed takes no clicks of its own. A click on it calls `onTap`, as when it
    /// closes the panel, and when it lands on a text editor, the editor takes it too, so one click puts you there.
    /// Without `onTap` a click on it does nothing, as under a form that stays until it's done.
    public func dimmed(_ isDimmed: Bool, onTap: (@MainActor () -> Void)? = nil) -> some View {
        Dim(isDimmed: isDimmed, onTap: onTap, content: self)
    }
}

struct Dim<Content: View>: View, Primitive, InputHandler {
    let isDimmed: Bool
    let onTap: (@MainActor () -> Void)?
    let content: Content

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        let target = isDimmed ? 1.0 : 0.0
        let state = node.cache as? Showing ?? Showing(at: target, in: .milliseconds(120), out: .milliseconds(120))
        node.cache = state
        let shown = state.update(to: target, for: node, in: tree)
        children.append(ChildView(identity: [], view: Inherit(.dimmed(by: shown), content: content)))
    }

    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard isDimmed, case .press = mouse.action else { return .ignored }
        guard let onTap else { return .handled }
        onTap()
        if let content = node.children.first { tree.passClickToField(mouse, in: content) }
        return .handled
    }
}
