extension View {
    /// Sets the terminal's title, as its tab or window shows it, while this view is on screen. Where several views
    /// set one, the one that appeared last wins. Starling puts back the terminal's own title when the app quits.
    public func terminalTitle(_ title: String) -> some View {
        TerminalClaim(claims: \.titles, value: title, content: self)
    }

    /// Shows the terminal's progress indicator, one that never ends, while this view is on screen and `isActive`, as
    /// Ghostty and iTerm2 draw it in their tab. Terminals that don't show progress are left alone.
    public func terminalProgress(_ isActive: Bool) -> some View {
        TerminalClaim(claims: \.progress, value: isActive, content: self)
    }

    /// Posts a desktop notification through the terminal when this view first appears while the terminal's window
    /// isn't focused, as a new request does while you're away. One that first appears while you're looking never
    /// posts, and each `id` posts once. Terminals that don't post notifications, or don't say when they're focused,
    /// are left alone.
    public func terminalNotification(id: String, title: String, body: String) -> some View {
        TerminalNotifying(notification: TerminalNotification(id: id, title: title, body: body), content: self)
    }
}

/// A desktop notification for the terminal to post.
struct TerminalNotification: Hashable {
    let id: String
    let title: String
    let body: String
}

struct TerminalNotifying<Content: View>: View, Modifier, Stateless {
    let notification: TerminalNotification
    let content: Content

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        tree.post(notification)
        collect(content, at: [], into: &children)
    }
}

extension TerminalNotifying: @MainActor Equatable where Content: Equatable {}

/// A view's claim on a value for the whole terminal, such as its title, while it's on screen.
struct TerminalClaim<Value: Equatable, Content: View>: View, Modifier, Stateless {
    let claims: ReferenceWritableKeyPath<ViewTree, TerminalClaims<Value>>
    let value: Value
    let content: Content

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        tree[keyPath: claims].claim(value, by: node.id)
        collect(content, at: [], into: &children)
    }

    func unmount(_ node: Node, from tree: ViewTree) { tree[keyPath: claims].release(by: node.id) }
}

extension TerminalClaim: @MainActor Equatable where Content: Equatable {}

/// Values that views claim for the whole terminal, such as its title, where the view that appeared last wins. A
/// node's id counts up as nodes appear, and a view claims as it appears, so the latest claim is the highest id's.
struct TerminalClaims<Value> {
    private var claims: [Int: Value] = [:]

    mutating func claim(_ value: Value, by node: Int) { claims[node] = value }
    mutating func release(by node: Int) { claims[node] = nil }

    var current: Value? { claims.max { $0.key < $1.key }?.value }
}
