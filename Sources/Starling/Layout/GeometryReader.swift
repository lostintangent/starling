/// A view made for the size it's given, which takes all the space it's offered. It's how a layout picks its
/// breakpoints: which panes dock and which become drawers at each width.
public struct GeometryReader<Content: View>: View, Primitive {
    public var body: Never { fatalError() }

    let content: (GeometryProxy) -> Content

    public init(@ViewBuilder content: @escaping (GeometryProxy) -> Content) {
        self.content = content
    }

    func children(of node: Node, into children: inout [ChildView]) {
        // Until it's laid out, the reader makes its content for the whole screen, the most it could be given.
        let state = node.cache as? GeometryState ?? GeometryState()
        node.cache = state
        let size = state.size ?? EnvironmentValues.current.size
        state.builtFor = size
        collect(content(GeometryProxy(size: size)), at: [], into: &children)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Size(columns: proposal.columns ?? tree.environment.size.columns, rows: proposal.rows ?? tree.environment.size.rows)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        let state = node.cache as? GeometryState ?? GeometryState()
        node.cache = state
        state.size = bounds.size
        // Content made for another size is made again, and laid out in the same frame.
        if state.builtFor != bounds.size { tree.invalidate(node) }
        for child in node.children {
            let size = tree.size(of: child, for: ProposedViewSize(bounds.size))
            tree.place(child, in: Rect(origin: bounds.origin, size: Size(columns: min(size.columns, bounds.size.columns),
                                                                         rows: min(size.rows, bounds.size.rows))))
        }
    }

    func drawsDifferently(from old: any View) -> Bool { false }
}

/// The size a `GeometryReader` was given.
public struct GeometryProxy: Hashable, Sendable {
    public let size: Size
}

final class GeometryState {
    var size: Size?
    var builtFor: Size?
}
