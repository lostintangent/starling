extension View {
    /// Lights what the pointer is over among the views inside, as the Mac does: a list's rows, what `.onTapGesture`
    /// makes tappable, and what `.onHover` follows. The fill is the surface under it mixed `amount` of the way toward
    /// the ink, over the lit view's whole frame, beneath anything it fills itself, as a selected row does. It shows
    /// only with 256 colors or more. Without it nothing lights, though `.onHover` still hears the pointer.
    public func hoverHighlight(_ amount: Double) -> some View {
        HoverSettings(amount: amount, content: self)
    }

    /// Keeps the views inside from lighting under the pointer, as a picture, a link or a field doesn't.
    public func hoverEffectDisabled(_ disabled: Bool = true) -> some View {
        HoverSettings(isDisabled: disabled, content: self)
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

struct HoverSettings<Content: View>: View, Modifier {
    var amount: Double?
    var isDisabled: Bool?
    let content: Content

    func inherit(_ inherited: inout Inherited) {
        if let amount { inherited.hoverAmount = amount }
        if let isDisabled { inherited.isHoverDisabled = isDisabled }
    }
}

struct HoverHandler<Content: View>: View, Modifier, HoverTarget {
    var isHitTestable: Bool { true }
    let action: @MainActor (Bool) -> Void
    let content: Content

    func hover(_ isHovering: Bool) { action(isHovering) }
}

/// A view the pointer lights, and tells when it comes and goes.
@MainActor
protocol HoverTarget {
    func hover(_ isHovering: Bool)
}

extension HoverTarget {
    func hover(_ isHovering: Bool) {}
}

/// A view whose rows each light under the pointer, as a list's do.
@MainActor
protocol HoverRows {
    func isLit(_ row: Node) -> Bool
}

extension ViewTree {
    /// Lights what's under the pointer at `point`, the nearest view the pointer lights, and unlights what was, or
    /// unlights it with no point, as a key or the window losing focus does. It returns whether that changed.
    @discardableResult
    func hover(at point: Point?) -> Bool {
        pointer = point
        let target = point.flatMap { point in
            let hit = floatingNodes.reversed().lazy.compactMap { self.node(at: point, in: $0) }.first
                ?? node(at: point, in: root)
            return hoverTarget(from: hit)
        }
        guard target?.id != hovered?.id else { return false }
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
            if next.view is any HoverTarget { return next }
            if next.primitive is TapHandling, !next.inherited.isHoverDisabled { return next }
            if let rows = next.parent?.primitive as? any HoverRows, !next.inherited.isHoverDisabled, rows.isLit(next) {
                return next
            }
            current = next.parent
        }
        return nil
    }

    private func light(_ node: Node, _ isLit: Bool) {
        node.isHovered = isLit
        (node.view as? any HoverTarget)?.hover(isLit)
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
        let ink = (environment.foreground ?? .default).components(default: environment.colorScheme.ink)
        let paper = (environment.background ?? .default).components(default: environment.colorScheme.paper)
        lit.style.background = Color.mix(inherited.style.background.components(default: paper), ink, by: amount)
        lit.isLit = true
        return lit
    }
}

/// A view that `.onTapGesture` makes tappable, which lights under the pointer.
protocol TapHandling {}
