extension View {
    /// Sets the terminal's title, as its tab or window shows it, while this view is on screen. Where several views
    /// set one, the one that appeared last wins. Starling puts back the terminal's own title when the app quits.
    public func terminalTitle(_ title: String) -> some View {
        TerminalTitle(title: title, content: self)
    }

    /// Shows the terminal's progress indicator, one that never ends, while this view is on screen and `isActive`, as
    /// Ghostty and iTerm2 draw it in their tab. Terminals that don't show progress are left alone.
    public func terminalProgress(_ isActive: Bool) -> some View {
        TerminalProgress(isActive: isActive, content: self)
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

struct TerminalNotifying<Content: View>: View, TransparentModifier {
    let notification: TerminalNotification
    let content: Content

    func children(of node: Node, into children: inout [ChildView]) {
        ViewTree.current?.post(notification)
        collect(content, at: [], into: &children)
    }
}

struct TerminalTitle<Content: View>: View, TransparentModifier {
    let title: String
    let content: Content

    func children(of node: Node, into children: inout [ChildView]) {
        ViewTree.current?.titles.claim(title, by: node.id)
        collect(content, at: [], into: &children)
    }

    func unmount(_ node: Node, from tree: ViewTree) { tree.titles.release(by: node.id) }
}

struct TerminalProgress<Content: View>: View, TransparentModifier {
    let isActive: Bool
    let content: Content

    func children(of node: Node, into children: inout [ChildView]) {
        ViewTree.current?.progress.claim(isActive, by: node.id)
        collect(content, at: [], into: &children)
    }

    func unmount(_ node: Node, from tree: ViewTree) { tree.progress.release(by: node.id) }
}

/// Values that views claim for the whole terminal, such as its title, where the view that appeared last wins.
struct TerminalClaims<Value> {
    private var claims: [Int: (order: Int, value: Value)] = [:]
    private var next = 0

    mutating func claim(_ value: Value, by node: Int) {
        if let claim = claims[node] {
            claims[node] = (claim.order, value)
        } else {
            claims[node] = (next, value)
            next += 1
        }
    }

    mutating func release(by node: Int) {
        claims[node] = nil
    }

    var current: Value? { claims.values.max { $0.order < $1.order }?.value }
}
