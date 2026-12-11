extension View {
    /// The ink of the text inside the view.
    public func foregroundStyle(_ color: Color) -> some View {
        Inherit(.style(Emphasis(foreground: color)), content: self)
    }

    /// The ink of what the view draws, and its ink while the view it's in is lit under the pointer, as a pane's edge
    /// takes the accent while the pointer's over it, to show it can be dragged.
    public func foregroundStyle(_ color: Color, hovered: Color) -> some View {
        Inherit(.style(Emphasis(foreground: color, hoveredForeground: hovered)), content: self)
    }

    /// The ink of the text inside, and the quieter ink the controls inside draw their labels and hints in, as
    /// SwiftUI's primary and secondary levels.
    public func foregroundStyle(_ primary: Color, _ secondary: Color) -> some View {
        Inherit(.controls(secondary: secondary), content: foregroundStyle(primary))
    }

    /// The color that marks where you are in the controls inside: a form's focused row and a menu's choice.
    public func tint(_ color: Color) -> some View {
        Inherit(.controls(tint: color), content: self)
    }

    /// The surfaces of the menus the controls inside open: their fill, the row you're on, and their edge, and the
    /// ink of a destructive item's title, which is the terminal's red unless it's given.
    public func menuColors(fill: Color, selection: Color, rule: Color, destructive: Color = .palette(1)) -> some View {
        Inherit(.controls(menu: MenuColors(fill: fill, selection: selection, rule: rule, destructive: destructive)),
                content: self)
    }

    /// The fill of what's selected in the text editors inside, under its own ink, where the terminal shows 256 colors
    /// or more. Without it, and with fewer colors, a selection shows in inverse.
    public func textSelectionColor(_ color: Color) -> some View {
        Inherit(.controls(textSelection: color), content: self)
    }

    public func bold(_ isActive: Bool = true) -> some View { emphasized(.bold, isActive) }
    public func dim(_ isActive: Bool = true) -> some View { emphasized(.dim, isActive) }
    public func italic(_ isActive: Bool = true) -> some View { emphasized(.italic, isActive) }
    public func underline(_ isActive: Bool = true) -> some View { emphasized(.underline, isActive) }
    public func strikethrough(_ isActive: Bool = true) -> some View { emphasized(.strikethrough, isActive) }
    /// Swaps the ink and the fill of the text inside, as a terminal's reverse video does.
    public func inverse(_ isActive: Bool = true) -> some View { emphasized(.inverse, isActive) }

    private func emphasized(_ attribute: Style.Attributes, _ isActive: Bool) -> some View {
        var emphasis = Emphasis()
        emphasis.fill(attribute, isActive)
        return Inherit(.style(emphasis), content: self)
    }

    /// How many lines the text inside may take, where nil is as many as it needs. One line doesn't wrap.
    public func lineLimit(_ limit: Int?) -> some View {
        Inherit(.text(lineLimit: .some(limit), minimumLines: 0), content: self)
    }

    /// The lines the text inside takes: as many as it needs from the range's lower bound to its upper, where a text
    /// editor scrolls, as a composer grows from one line to six.
    public func lineLimit(_ limit: ClosedRange<Int>) -> some View {
        Inherit(.text(lineLimit: .some(limit.upperBound), minimumLines: limit.lowerBound), content: self)
    }

    /// Where text inside that doesn't fit is cut.
    public func truncationMode(_ mode: Text.TruncationMode) -> some View {
        Inherit(.text(truncationMode: mode), content: self)
    }

    /// Mixes everything the view draws toward the terminal's background, keeping `opacity` of its own colors.
    public func opacity(_ opacity: Double) -> some View {
        Inherit(.opacity(opacity), content: self)
    }
}

/// A change to what the views inside inherit, which is all most modifiers make.
struct Inherit<Content: View>: View, Modifier, Stateless {
    let change: Change
    let content: Content

    init(_ change: Change, content: Content) {
        self.change = change
        self.content = content
    }

    enum Change: Equatable {
        /// A change to the style text draws in.
        case style(Emphasis)
        /// How many lines text takes, at most and at least, and where it's cut, each where it's given.
        case text(lineLimit: Int?? = nil, minimumLines: Int? = nil, truncationMode: Text.TruncationMode? = nil)
        /// Mixes what the views draw toward the terminal's background, and images by `images` where it's given,
        /// since each opacity is an image of its own to send. Views that are inert take no clicks.
        case opacity(Double, images: Double? = nil, isInert: Bool = false)
        /// What the controls inside draw with, each where it's given.
        case controls(tint: Color? = nil, secondary: Color? = nil, menu: MenuColors? = nil, textSelection: Color? = nil,
                      textFieldStyle: TextFieldStyle? = nil)
        case hover(amount: Double? = nil, isDisabled: Bool? = nil)
        case scrollPosition(Reference<ScrollPosition>)
        case shimmer(Shimmer)

        /// How much of its color what's under a drawer or a panel keeps.
        static var dimmed: Double { 0.45 }

        /// What a drawer or a panel dims, `shown` of the way. Text dims with it, and images step there once as it
        /// starts, so each is sent once dimmed rather than once for every frame. It takes no clicks while it's dimmed.
        static func dimmed(by shown: Double) -> Change {
            .opacity(1 - (1 - dimmed) * shown, images: shown > 0 ? dimmed : 1, isInert: shown > 0)
        }
    }

    func inherit(_ inherited: inout Inherited) {
        switch change {
        case .style(let emphasis):
            inherited.style = emphasis.applied(to: inherited.style, isHovered: inherited.isHovered)
        case .text(let lineLimit, let minimumLines, let truncationMode):
            if let lineLimit { inherited.lineLimit = lineLimit }
            if let minimumLines { inherited.minimumLines = minimumLines }
            if let truncationMode { inherited.truncationMode = truncationMode }
        case .opacity(let opacity, let images, let isInert):
            inherited.opacity *= opacity
            inherited.imageOpacity *= images ?? opacity
            if isInert { inherited.isInert = true }
        case .controls(let tint, let secondary, let menu, let textSelection, let textFieldStyle):
            if let tint { inherited.tint = tint }
            if let secondary { inherited.secondary = secondary }
            if let menu { inherited.menuColors = menu }
            if let textSelection { inherited.textSelection = textSelection }
            if let textFieldStyle { inherited.textFieldStyle = textFieldStyle }
        case .hover(let amount, let isDisabled):
            if let amount { inherited.hoverAmount = amount }
            if let isDisabled { inherited.isHoverDisabled = isDisabled }
        case .scrollPosition(let position):
            inherited.scrollPosition = position
        case .shimmer(let shimmer):
            inherited.shimmer = shimmer
        }
    }
}

extension Inherit: @MainActor Equatable where Content: Equatable {}

/// The surfaces of a menu that floats over the views.
struct MenuColors: Equatable {
    var fill = Color.default
    var selection = Color.default
    var rule = Color.default
    var destructive = Color.palette(1)
}
