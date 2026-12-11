extension View {
    /// A panel attached to one of this view's edges that floats over the views around it while `isPresented`, as a
    /// menu does. On the top or the bottom, its leading edge lines up with this view's. On the leading or the trailing
    /// side, its top lines up with this view's, moved up only as far as it needs to fit. Padding in the panel moves it
    /// along, and it moves to the opposite edge when `arrowEdge`'s side has too little room and the other has more.
    /// Above or below, a panel taller than its side's room moves over this view as far as it needs to stay whole. It
    /// stays inside the room `safeAreaInset` leaves, draws over everything and takes clicks first, while the keyboard
    /// stays where it is.
    ///
    /// A press outside the panel and this view sets `isPresented` to false, as a menu closes when you click away. The
    /// press goes on only to a text field under it, which takes it as a click, or to another view with a popover that
    /// a press outside closes, so a click on another chip switches to its panel. A press on this view goes to it as
    /// usual, so the view's own tap can close the panel.
    ///
    /// With `presentsOnHover`, the pointer resting on this view for half a second sets `isPresented` to true, as the
    /// Mac's popovers open, and once the pointer has been off both this view and the panel for 0.3 s, which lets it
    /// cross from one to the other, sets it to false. The pointer closes only what it opened: a panel the app opened,
    /// a click landed in, or that has the keyboard is the app's to close. A panel that closes while the pointer rests
    /// here opens again only once the pointer has left and come back. Views that share one value through their
    /// bindings, each presented while it holds theirs, show one panel among them, which moves to whichever the
    /// pointer rests on next.
    public func popover<Panel: View>(isPresented: Binding<Bool>, arrowEdge: Edge = .top, presentsOnHover: Bool = false,
                                     @ViewBuilder content: () -> Panel) -> some View {
        Popover(arrowEdge: arrowEdge, binding: isPresented, presentsOnHover: presentsOnHover, anchor: self,
                panel: isPresented.wrappedValue ? content() : nil)
    }

    /// A panel as above that shows while `isPresented`, which the app's model decides, as a mention menu follows the
    /// caret. A press outside it goes where it lands, and leaves the panel to the model.
    public func popover<Panel: View>(isPresented: Bool, arrowEdge: Edge = .top,
                                     @ViewBuilder content: () -> Panel) -> some View {
        Popover(arrowEdge: arrowEdge, binding: nil, presentsOnHover: false, anchor: self,
                panel: isPresented ? content() : nil)
    }
}

struct Popover<Anchor: View, Panel: View>: View, Primitive, Dismissible {
    let arrowEdge: Edge
    /// What presents it, when that's a binding, which a press outside sets false and the pointer may set.
    let binding: Binding<Bool>?
    let presentsOnHover: Bool
    let anchor: Anchor
    /// The panel, which is only made while it's presented.
    let panel: Panel?

    var isPresented: Bool { panel != nil }
    // Whether it's presented was read where it was made.
    var readsNothing: Bool { !runsAppCode(gathering: anchor) && !(panel.map { runsAppCode(gathering: $0) } ?? false) }

    // Only a popover that a press outside closes is one a press looks for.
    func mount(_ node: Node, in tree: ViewTree) { if binding != nil { tree.dismissibles.insert(node.id) } }
    func unmount(_ node: Node, from tree: ViewTree) { tree.dismissibles.remove(node.id) }

    func children(into children: inout [ChildView]) {
        collect(anchor, at: [.first], into: &children)
        if let panel { children.append(ChildView(identity: [.second], view: panel)) }
    }

    /// The anchor's nodes and the panel's, which comes last while it's presented.
    private func split(_ node: Node) -> (anchor: ArraySlice<Node>, panel: Node?) {
        guard let last = node.panel else { return (node.children[...], nil) }
        return (node.children.dropLast(), last)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Stack.size(ofContent: split(node).anchor, for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        let (anchor, panel) = split(node)
        Stack.place(content: anchor, in: bounds, tree: tree)
        guard let panel else { return }
        tree.float(panel)
        placePanel(panel, beside: bounds, within: tree.safeArea(around: node), tree: tree)
    }

    private func placePanel(_ panel: Node, beside bounds: Rect, within area: Rect, tree: ViewTree) {
        func room(_ edge: Edge) -> Int {
            switch edge {
            case .top: max(0, bounds.minRow - area.minRow)
            case .bottom: max(0, area.maxRow - bounds.maxRow)
            case .leading: max(0, bounds.minColumn - area.minColumn)
            case .trailing: max(0, area.maxColumn - bounds.maxColumn)
            }
        }
        let other: Edge = switch arrowEdge {
        case .top: .bottom
        case .bottom: .top
        case .leading: .trailing
        case .trailing: .leading
        }
        let isBeside = arrowEdge == .leading || arrowEdge == .trailing
        if isBeside {
            let wanted = tree.size(of: panel, for: ProposedViewSize(columns: nil, rows: area.size.rows)).columns
            let edge = wanted > room(arrowEdge) && room(other) > room(arrowEdge) ? other : arrowEdge
            var size = tree.size(of: panel, for: ProposedViewSize(columns: room(edge), rows: area.size.rows))
            size = Size(columns: min(size.columns, room(edge)), rows: min(size.rows, area.size.rows))
            let column = edge == .trailing ? bounds.maxColumn : bounds.minColumn - size.columns
            let row = max(area.minRow, min(bounds.minRow, area.maxRow - size.rows))
            tree.place(panel, in: Rect(column: column, row: row, columns: size.columns, rows: size.rows))
        } else {
            let columns = max(0, area.maxColumn - bounds.minColumn)
            let wanted = tree.size(of: panel, for: ProposedViewSize(columns: columns, rows: nil)).rows
            let edge = wanted > room(arrowEdge) && room(other) > room(arrowEdge) ? other : arrowEdge
            var size = tree.size(of: panel, for: ProposedViewSize(columns: columns, rows: room(edge)))
            size = Size(columns: min(size.columns, area.size.columns), rows: min(size.rows, area.size.rows))
            let column = max(area.minColumn, min(bounds.minColumn, area.maxColumn - size.columns))
            // A panel taller than its side's room, even offered only that, moves over its anchor as far as it needs
            // to stay whole.
            let row = max(area.minRow, min(edge == .top ? bounds.minRow - size.rows : bounds.maxRow,
                                           area.maxRow - size.rows))
            tree.place(panel, in: Rect(column: column, row: row, columns: size.columns, rows: size.rows))
        }
    }

    /// Places the panel again within `area`, which changed though the anchor didn't move.
    func placePanelAgain(of node: Node, tree: ViewTree) {
        guard let panel = split(node).panel else { return }
        placePanel(panel, beside: node.frame, within: tree.safeArea(around: node), tree: tree)
    }
}

/// A popover, whose panel places itself again when the room around it changes.
@MainActor
protocol Floating {
    func placePanelAgain(of node: Node, tree: ViewTree)
}

extension Popover: Floating {}

/// A popover, which a press outside closes when it has a binding, and the pointer presents when it does on hover.
@MainActor
protocol Dismissible {
    var isPresented: Bool { get }
    var binding: Binding<Bool>? { get }
    var presentsOnHover: Bool { get }
}

private extension Node {
    /// A popover's panel, while it's presented.
    var panel: Node? { children.last.flatMap { $0.identity == [.second] ? $0 : nil } }
}

/// Where the pointer is for a popover that opens on hover: on its anchor, or its panel while it shows, and since when,
/// and whether the pointer opened the panel.
final class Hovering {
    /// How long the pointer rests on the anchor before the panel opens, and how long it may be off both before a panel
    /// it opened closes.
    static let rest = Duration.milliseconds(500)
    static let grace = Duration.milliseconds(300)

    var isOver = false
    var since = Duration.zero
    /// Whether the pointer opened the panel, which its leaving closes.
    var openedByPointer = false
    /// Whether the panel has shown since the pointer came, so it waits for the pointer to leave and come back.
    var isSpent = false

    /// When the pointer next opens or closes the panel, for a panel shown or not.
    func deadline(isPresented: Bool) -> Duration? {
        if !isPresented, isOver, !isSpent { return since + Self.rest }
        if isPresented, openedByPointer, !isOver { return since + Self.grace }
        return nil
    }
}

extension ViewTree {
    /// Closes each presented popover that `mouse`, a press, lands outside of, and returns whether one a click opens
    /// closed, in which case the press goes on only to a text field or to another such popover's anchor under it. One
    /// that opens on hover is a glance, so closing it keeps nothing from the press. A press in a panel the pointer
    /// opened makes it the app's.
    func dismissPopovers(for mouse: Mouse) -> Bool {
        var dismissed = false
        for id in dismissibles.sorted() {
            guard let node = nodes[id], let popover = node.primitive as? any Dismissible, popover.isPresented,
                  let binding = popover.binding else { continue }
            if let inside = node.children.first(where: { $0.isPlaced && $0.frame.contains(mouse.position) }) {
                if inside === node.panel { (node.cache as? Hovering)?.openedByPointer = false }
                continue
            }
            binding.wrappedValue = false
            if !popover.presentsOnHover { dismissed = true }
        }
        return dismissed
    }

    /// Notes which popovers that open on hover the pointer at `point`, over `hit`, is on.
    func followPointer(to point: Point, over hit: Node?) {
        for id in dismissibles {
            guard let node = nodes[id], (node.primitive as? any Dismissible)?.presentsOnHover == true else { continue }
            let hovering = node.cache as? Hovering ?? Hovering()
            node.cache = hovering
            let isOver = isPointer(at: point, over: hit, on: node)
            guard isOver != hovering.isOver else { continue }
            hovering.isOver = isOver
            hovering.since = time
            if !isOver { hovering.isSpent = false }
            hoverIsDue = true
        }
    }

    /// Whether the pointer is on a popover's panel, which floats over everything, or its anchor, where nothing else
    /// floats over it and nothing clips it away.
    private func isPointer(at point: Point, over hit: Node?, on node: Node) -> Bool {
        if let panel = node.panel, panel.isPlaced, panel.frame.contains(point) { return true }
        guard node.isPlaced, node.frame.contains(point) else { return false }
        guard let hit else { return true }
        return isNode(hit, inside: node) || isNode(node, inside: hit)
    }

    /// When the pointer next opens or closes a popover.
    var nextHoverDeadline: Duration? {
        var next: Duration?
        for id in dismissibles {
            guard let node = nodes[id], let popover = node.primitive as? any Dismissible, popover.presentsOnHover,
                  let deadline = (node.cache as? Hovering)?.deadline(isPresented: popover.isPresented) else { continue }
            next = min(next ?? deadline, deadline)
        }
        return next
    }

    /// Opens each popover the pointer has rested on, and closes each it opened and has left, as of now. While a menu
    /// is open, the pointer shows nothing else, as on the Mac: what it opened closes, and what it rests on waits for it
    /// to leave and come back.
    func settleHovering() {
        guard hoverIsDue else { return }
        hoverIsDue = false
        let isMenuOpen = openMenu != nil
        for id in dismissibles.sorted() {
            guard let node = nodes[id], let popover = node.primitive as? any Dismissible, popover.presentsOnHover,
                  let binding = popover.binding, let hovering = node.cache as? Hovering else { continue }
            // Read as the app holds it now, since a panel that shares its value with others may have moved.
            let isPresented = binding.wrappedValue
            if isMenuOpen {
                hovering.isSpent = hovering.isSpent || hovering.isOver
                if isPresented, hovering.openedByPointer {
                    hovering.openedByPointer = false
                    binding.wrappedValue = false
                }
                continue
            }
            if isPresented {
                hovering.isSpent = hovering.isSpent || hovering.isOver
            } else {
                hovering.openedByPointer = false
            }
            guard let deadline = hovering.deadline(isPresented: isPresented), deadline <= time else { continue }
            if isPresented {
                hovering.openedByPointer = false
                if let panel = node.panel, hasKeyboard(inside: panel) { continue }
                binding.wrappedValue = false
            } else {
                hovering.openedByPointer = true
                hovering.isSpent = true
                binding.wrappedValue = true
            }
        }
    }

    /// Whether a view inside `node` has the keyboard.
    private func hasKeyboard(inside node: Node) -> Bool {
        focusTargets.contains { id in
            guard let target = nodes[id], let focus = target.view as? any FocusTarget else { return false }
            return focus.hasKeyboard(in: target) && isNode(target, inside: node)
        }
    }

    /// Whether a press at `point` that closed a popover or a menu still reaches `hit`: a text field, or the anchor of a
    /// popover that a press outside it closes and the pointer doesn't open, as a chip's click opens its own, wherever
    /// the view that takes the press is around it. A click on what the pointer opens a popover on does something
    /// else, as a row's does.
    func takesPressPastPopover(_ hit: Node?, at point: Point) -> Bool {
        var current = hit
        while let next = current {
            if next.view is EditableText { return true }
            current = next.parent
        }
        for id in dismissibles {
            guard let node = nodes[id], let popover = node.primitive as? any Dismissible, popover.binding != nil,
                  !popover.presentsOnHover else { continue }
            if node.children.contains(where: { $0.identity.first == .first && $0.isPlaced && $0.frame.contains(point) }) {
                return true
            }
        }
        return false
    }
}
