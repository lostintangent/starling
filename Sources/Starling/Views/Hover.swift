extension View {
    /// Lights what the pointer is over among the views inside, as the Mac does: a list's rows, what `.onTapGesture`
    /// makes tappable, and what `.onHover` follows. The fill is the surface under it mixed `amount` of the way toward
    /// the ink, over the lit view's whole frame, beneath anything it fills itself, as a selected row does. It shows
    /// only with 256 colors or more. Without it nothing lights, though `.onHover` still hears the pointer.
    public func hoverHighlight(_ amount: Double) -> some View {
        Inherit(.hover(amount: amount), content: self)
    }

    /// Keeps the views inside from lighting under the pointer, as a picture, a link or a field doesn't.
    public func hoverEffectDisabled(_ disabled: Bool = true) -> some View {
        Inherit(.hover(isDisabled: disabled), content: self)
    }

    /// Runs `action` with true when the pointer comes onto the view, and with false when it goes onto another, a key
    /// is pressed, or the terminal's window loses focus. Moving within the view runs nothing.
    public func onHover(perform action: @escaping @MainActor (Bool) -> Void) -> some View {
        HoverHandler(action: action, content: self)
    }
}

extension Text {
    /// The ink of the text, and its ink while the view it's in is lit under the pointer, as a quiet control brightens.
    public func foregroundStyle(_ color: Color, hovered: Color) -> Text {
        emphasized { emphasis in
            emphasis.foreground = emphasis.foreground ?? color
            emphasis.hoveredForeground = emphasis.hoveredForeground ?? hovered
        }
    }
}

struct HoverHandler<Content: View>: View, Modifier, Stateless {
    var isHitTestable: Bool { true }
    var followsPointer: Bool { true }
    let action: @MainActor (Bool) -> Void
    let content: Content

    func pointer(isOver: Bool) { action(isOver) }
}

extension ViewTree {
    /// Lights what's under the pointer at `point`, the nearest view the pointer lights, and unlights what was, or
    /// unlights it with no point, as a key or the window losing focus does, and shows the pointer style of what's under
    /// it. It returns whether either changed.
    @discardableResult
    func hover(at point: Point?) -> Bool {
        pointer = point
        let hit = point.flatMap { node(at: $0) }
        // A key or the window losing focus unlights, but the pointer hasn't moved off a popover that opens on hover.
        if let point { followPointer(to: point, over: hit) }
        let style = pointerStyle(from: hit)
        let styleChanged = style != buffer.pointerStyle
        buffer.pointerStyle = style
        let target = hoverTarget(from: hit)
        guard target?.id != hovered?.id else { return styleChanged }
        let left = hovered
        hovered = target
        if let left { light(left, false) }
        if let target { light(target, true) }
        return true
    }

    /// Notes whether the terminal's window has focus. Terminals don't say when the pointer leaves the window, so
    /// losing focus stands for it.
    package func focus(_ isFocused: Bool) {
        environment.isFocused = isFocused
        if !isFocused { hover(at: nil) }
    }

    /// The nearest view from `node` up that the pointer lights or that follows it.
    private func hoverTarget(from node: Node?) -> Node? {
        var current = node
        while let next = current {
            if next.inherited.isInert { return nil }
            if let primitive = next.primitive {
                if primitive.followsPointer { return next }
                if primitive.lightsUnderPointer, !next.inherited.isHoverDisabled { return next }
            }
            if !next.inherited.isHoverDisabled, next.parent?.primitive?.lightsRow(next) ?? false { return next }
            current = next.parent
        }
        return nil
    }

    private func light(_ node: Node, _ isLit: Bool) {
        node.isHovered = isLit
        node.primitive?.pointer(isOver: isLit)
        guard nodes[node.id] === node, let parent = node.parent else { return }
        var inherited = parent.inherited
        parent.primitive?.inherit(&inherited, from: parent)
        relight(node, inherited: inherited)
    }

    /// What a node inherits while it's lit: its subtree knows, and it fills with the surface under it mixed toward
    /// the ink, where the terminal shows 256 colors or more.
    func lit(_ inherited: Inherited) -> Inherited {
        var lit = inherited
        lit.isHovered = true
        guard let amount = inherited.hoverAmount, !inherited.isHoverDisabled,
              environment.capabilities.colorDepth > .ansi else { return lit }
        lit.style.background = Color.mix(inherited.style.background.components(default: paper), ink, by: amount)
        lit.isLit = true
        return lit
    }
}

