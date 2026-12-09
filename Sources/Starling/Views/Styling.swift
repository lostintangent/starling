extension View {
    /// The ink of the text inside the view.
    public func foregroundStyle(_ color: Color) -> some View {
        Styled(emphasis: Emphasis(foreground: color), content: self)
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

/// Mixes what its content draws toward the terminal's background.
struct Faded<Content: View>: View, Modifier {
    let opacity: Double
    let isInert: Bool
    let content: Content

    func inherit(_ inherited: inout Inherited) {
        inherited.opacity *= opacity
        inherited.imageOpacity *= opacity
        if isInert { inherited.isInert = true }
    }
}

// A container or modifier is Equatable when what it holds is, so a row that hasn't changed skips its subtree.
extension Styled: @MainActor Equatable where Content: Equatable {}
extension TextSettings: @MainActor Equatable where Content: Equatable {}
extension Faded: @MainActor Equatable where Content: Equatable {}
