extension Int {
    /// A length with no limit, as in `.frame(maxWidth: .infinity)`.
    public static let infinity = Int.max
}

extension View {
    /// Space around the view, one cell on each of `edges` by default.
    public func padding(_ edges: Edge.Set = .all, _ length: Int = 1) -> some View {
        Padding(insets: EdgeInsets(edges, length), content: self)
    }

    public func padding(_ length: Int) -> some View {
        Padding(insets: EdgeInsets(.all, length), content: self)
    }

    public func padding(_ insets: EdgeInsets) -> some View {
        Padding(insets: insets, content: self)
    }

    /// A fixed size on either axis, with the view aligned within it.
    public func frame(width: Int? = nil, height: Int? = nil, alignment: Alignment = .center) -> some View {
        Frame(minWidth: width, maxWidth: width, minHeight: height, maxHeight: height, alignment: alignment, content: self)
    }

    /// A size between limits, where a maximum of `.infinity` takes all the space offered.
    public func frame(minWidth: Int? = nil, maxWidth: Int? = nil, minHeight: Int? = nil, maxHeight: Int? = nil,
                      alignment: Alignment = .center) -> some View {
        Frame(minWidth: minWidth, maxWidth: maxWidth, minHeight: minHeight, maxHeight: maxHeight, alignment: alignment,
              content: self)
    }

    /// Which views in a stack are offered space first, where higher goes first and the default is 0.
    public func layoutPriority(_ priority: Double) -> some View {
        LayoutPriority(priority: priority, content: self)
    }

    /// A color filling the view's frame, beneath it, which text in it draws on.
    public func background(_ color: Color) -> some View {
        BackgroundColor(color: color, content: self)
    }

    /// A view behind this one, offered and aligned to its size.
    public func background<Background: View>(alignment: Alignment = .center,
                                             @ViewBuilder _ background: () -> Background) -> some View {
        Decoration(alignment: alignment, isAbove: false, decoration: background(), content: self)
    }

    /// A view in front of this one, offered and aligned to its size.
    public func overlay<Overlay: View>(alignment: Alignment = .center, @ViewBuilder _ overlay: () -> Overlay) -> some View {
        Decoration(alignment: alignment, isAbove: true, decoration: overlay(), content: self)
    }
}

struct Padding<Content: View>: View, Modifier, Stateless {
    let insets: EdgeInsets
    let content: Content

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        let horizontal = insets.leading + insets.trailing, vertical = insets.top + insets.bottom
        let inner = ProposedViewSize(columns: proposal.columns.map { max(0, $0 - horizontal) },
                                     rows: proposal.rows.map { max(0, $0 - vertical) })
        let size = node.contentSize(for: inner, in: tree)
        return Size(columns: size.columns + horizontal, rows: size.rows + vertical)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        node.placeContent(in: Rect(column: bounds.minColumn + insets.leading, row: bounds.minRow + insets.top,
                                   columns: max(0, bounds.size.columns - insets.leading - insets.trailing),
                                   rows: max(0, bounds.size.rows - insets.top - insets.bottom)), tree: tree)
    }
}

/// A frame around a view: a length between limits on either axis, where a missing limit is the content's own length
/// and equal limits fix it, with the content aligned within.
struct Frame<Content: View>: View, Modifier, Stateless {
    let minWidth: Int?, maxWidth: Int?, minHeight: Int?, maxHeight: Int?
    let alignment: Alignment
    let content: Content

    /// A length both limits fix, which the frame offers its content whatever it's offered.
    private static func fixed(_ lower: Int?, _ upper: Int?) -> Int? { lower == upper ? lower : nil }

    private static func clamp(_ value: Int?, _ lower: Int?, _ upper: Int?) -> Int? {
        fixed(lower, upper) ?? value.map { min(max($0, lower ?? 0), upper ?? .max) }
    }

    /// The frame's length on one axis: what's offered, kept between the limits, where a missing limit is the
    /// content's own length.
    private static func length(proposed: Int?, content: Int, lower: Int?, upper: Int?) -> Int {
        let upperBound = upper ?? content
        let lowerBound = min(lower ?? content, upperBound)
        guard let proposed else { return max(lower ?? 0, min(content, upperBound)) }
        return max(lower ?? lowerBound, min(proposed, upperBound) < lowerBound ? lowerBound : min(proposed, upperBound))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        if let columns = Self.fixed(minWidth, maxWidth), let rows = Self.fixed(minHeight, maxHeight) {
            return Size(columns: columns, rows: rows)
        }
        let inner = ProposedViewSize(columns: Self.clamp(proposal.columns, minWidth, maxWidth),
                                     rows: Self.clamp(proposal.rows, minHeight, maxHeight))
        let size = node.contentSize(for: inner, in: tree)
        return Size(columns: Self.length(proposed: proposal.columns, content: size.columns, lower: minWidth, upper: maxWidth),
                    rows: Self.length(proposed: proposal.rows, content: size.rows, lower: minHeight, upper: maxHeight))
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        let inner = ProposedViewSize(columns: Self.fixed(minWidth, maxWidth) ?? bounds.size.columns,
                                     rows: Self.fixed(minHeight, maxHeight) ?? bounds.size.rows)
        let size = node.contentSize(for: inner, in: tree)
        let fitted = Size(columns: min(size.columns, bounds.size.columns), rows: min(size.rows, bounds.size.rows))
        node.placeContent(in: Rect(origin: alignment.origin(of: fitted, in: bounds), size: fitted), tree: tree)
    }
}

struct LayoutPriority<Content: View>: View, Modifier, Stateless {
    let priority: Double
    let content: Content

    var layoutPriority: Double? { priority }
}

struct BackgroundColor<Content: View>: View, Modifier, Stateless {
    var isHitTestable: Bool { true }
    let color: Color
    let content: Content

    func inherit(_ inherited: inout Inherited) { inherited.style.background = color }

    func draw(_ node: Node, in region: Region) {
        region.fill(Rect(origin: .zero, size: region.size), style: region.style.background(color))
    }

    func drawsDifferently(from old: any View) -> Bool { (old as? Self)?.color != color }
}

/// A background or an overlay: a view sized and aligned to the content it decorates.
struct Decoration<Decorating: View, Content: View>: View, Primitive {
    let alignment: Alignment
    let isAbove: Bool
    let decoration: Decorating
    let content: Content

    var readsNothing: Bool { !runsAppCode(gathering: decoration) && !runsAppCode(gathering: content) }

    // The content comes first, and a background draws before it by being placed first among the children.
    func children(into children: inout [ChildView]) {
        if isAbove {
            collect(content, at: [.first], into: &children)
            collect(decoration, at: [.second], into: &children)
        } else {
            collect(decoration, at: [.second], into: &children)
            collect(content, at: [.first], into: &children)
        }
    }

    /// The content's nodes and the decoration's, which come after them above it and before them beneath it.
    private func split(_ node: Node) -> (content: ArraySlice<Node>, decoration: ArraySlice<Node>) {
        let children = node.children
        let boundary = isAbove ? children.firstIndex { $0.identity.first == .second } ?? children.endIndex
            : children.firstIndex { $0.identity.first == .first } ?? children.endIndex
        return isAbove ? (children[..<boundary], children[boundary...]) : (children[boundary...], children[..<boundary])
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Stack.size(ofContent: split(node).content, for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        let (content, decoration) = split(node)
        Stack.place(content: content, in: bounds, tree: tree)
        for child in decoration {
            let size = tree.size(of: child, for: ProposedViewSize(bounds.size))
            let fitted = Size(columns: min(size.columns, bounds.size.columns), rows: min(size.rows, bounds.size.rows))
            tree.place(child, in: Rect(origin: alignment.origin(of: fitted, in: bounds), size: fitted))
        }
    }
}

extension Padding: @MainActor Equatable where Content: Equatable {}
extension Frame: @MainActor Equatable where Content: Equatable {}
extension LayoutPriority: @MainActor Equatable where Content: Equatable {}
extension BackgroundColor: @MainActor Equatable where Content: Equatable {}
extension Decoration: @MainActor Equatable where Decorating: Equatable, Content: Equatable {}
