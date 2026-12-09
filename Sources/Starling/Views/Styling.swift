extension View {
    /// The ink of the text inside the view.
    public func foregroundStyle(_ color: Color) -> some View {
        Styled(emphasis: Emphasis(foreground: color), content: self)
    }

    /// The ink of the text inside, and the quieter ink the controls inside draw their labels and hints in, as
    /// SwiftUI's primary and secondary levels.
    public func foregroundStyle(_ primary: Color, _ secondary: Color) -> some View {
        ControlColors(secondary: secondary, content: foregroundStyle(primary))
    }

    /// The color that marks where you are in the controls inside: a form's focused row and a menu's choice.
    public func tint(_ color: Color) -> some View {
        ControlColors(tint: color, content: self)
    }

    /// The surfaces of the menus the controls inside open: their fill, the row you're on, and their edge.
    public func menuColors(fill: Color, selection: Color, rule: Color) -> some View {
        ControlColors(menu: MenuColors(fill: fill, selection: selection, rule: rule), content: self)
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
        return Styled(emphasis: emphasis, content: self)
    }

    /// How many lines the text inside may take, where nil is as many as it needs. One line doesn't wrap.
    public func lineLimit(_ limit: Int?) -> some View {
        TextSettings(lineLimit: .some(limit), minimumLines: 0, truncationMode: nil, content: self)
    }

    /// The lines the text inside takes: as many as it needs from the range's lower bound to its upper, where a text
    /// editor scrolls, as a composer grows from one line to six.
    public func lineLimit(_ limit: ClosedRange<Int>) -> some View {
        TextSettings(lineLimit: .some(limit.upperBound), minimumLines: limit.lowerBound, truncationMode: nil,
                     content: self)
    }

    /// Where text inside that doesn't fit is cut.
    public func truncationMode(_ mode: Text.TruncationMode) -> some View {
        TextSettings(lineLimit: nil, minimumLines: nil, truncationMode: mode, content: self)
    }

    /// Mixes everything the view draws toward the terminal's background, keeping `opacity` of its own colors.
    public func opacity(_ opacity: Double) -> some View {
        Faded(opacity: opacity, isInert: false, content: self)
    }
}

/// A change to the style its content inherits.
struct Styled<Content: View>: View, Modifier {
    let emphasis: Emphasis
    let content: Content

    func inherit(_ inherited: inout Inherited) { inherited.style = emphasis.applied(to: inherited.style) }
}

struct TextSettings<Content: View>: View, Modifier {
    let lineLimit: Int??
    let minimumLines: Int?
    let truncationMode: Text.TruncationMode?
    let content: Content

    func inherit(_ inherited: inout Inherited) {
        if let lineLimit { inherited.lineLimit = lineLimit }
        if let minimumLines { inherited.minimumLines = minimumLines }
        if let truncationMode { inherited.truncationMode = truncationMode }
    }
}

/// Mixes what its content draws toward the terminal's background. Images take `imageOpacity` where it's given, since
/// each opacity is an image of its own to send.
struct Faded<Content: View>: View, Modifier {
    let opacity: Double
    var imageOpacity: Double?
    let isInert: Bool
    let content: Content

    func inherit(_ inherited: inout Inherited) {
        inherited.opacity *= opacity
        inherited.imageOpacity *= imageOpacity ?? opacity
        if isInert { inherited.isInert = true }
    }
}

extension Faded {
    /// How much of its color what's under a drawer or a panel keeps.
    static var dimmed: Double { 0.45 }

    /// What a drawer or a panel dims, `shown` of the way. Text dims with it, and images step there once as it starts,
    /// so each is sent once dimmed rather than once for every frame. It takes no clicks of its own while it's dimmed.
    init(dimmedBy shown: Double, content: Content) {
        self.init(opacity: 1 - (1 - Self.dimmed) * shown, imageOpacity: shown > 0 ? Self.dimmed : 1, isInert: shown > 0,
                  content: content)
    }
}

// A container or modifier is Equatable when what it holds is, so a row that hasn't changed skips its subtree.
extension Styled: @MainActor Equatable where Content: Equatable {}
extension TextSettings: @MainActor Equatable where Content: Equatable {}
extension Faded: @MainActor Equatable where Content: Equatable {}

/// The surfaces of a menu that floats over the views.
struct MenuColors: Equatable {
    var fill = Color.default
    var selection = Color.default
    var rule = Color.default
}

/// What the controls inside draw with.
struct ControlColors<Content: View>: View, Modifier {
    var tint: Color?
    var secondary: Color?
    var menu: MenuColors?
    let content: Content

    func inherit(_ inherited: inout Inherited) {
        if let tint { inherited.tint = tint }
        if let secondary { inherited.secondary = secondary }
        if let menu { inherited.menuColors = menu }
    }
}
