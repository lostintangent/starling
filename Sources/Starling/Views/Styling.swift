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
        TextSettings(lineLimit: .some(limit), truncationMode: nil, content: self)
    }

    /// Where text inside that doesn't fit is cut.
    public func truncationMode(_ mode: Text.TruncationMode) -> some View {
        TextSettings(lineLimit: nil, truncationMode: mode, content: self)
    }

    /// Mixes everything the view draws toward the terminal's background, keeping `opacity` of its own colors.
    public func opacity(_ opacity: Double) -> some View {
        Faded(opacity: opacity, isInert: false, content: self)
    }
}

/// A change to the style its content inherits.
struct Styled<Content: View>: View, Primitive {
    let emphasis: Emphasis
    let content: Content

    func children(into children: inout [ChildView]) { collect(content, at: [], into: &children) }
    func inherit(_ inherited: inout Inherited) { inherited.style = emphasis.applied(to: inherited.style) }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        node.contentSize(for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) { node.placeContent(in: bounds, tree: tree) }
    func drawsDifferently(from old: any View) -> Bool { false }
}

struct TextSettings<Content: View>: View, Primitive {
    let lineLimit: Int??
    let truncationMode: Text.TruncationMode?
    let content: Content

    func children(into children: inout [ChildView]) { collect(content, at: [], into: &children) }

    func inherit(_ inherited: inout Inherited) {
        if let lineLimit { inherited.lineLimit = lineLimit }
        if let truncationMode { inherited.truncationMode = truncationMode }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        node.contentSize(for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) { node.placeContent(in: bounds, tree: tree) }
    func drawsDifferently(from old: any View) -> Bool { false }
}

/// Mixes what its content draws toward the terminal's background.
struct Faded<Content: View>: View, TransparentModifier {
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
