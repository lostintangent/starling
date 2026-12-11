import Observation

extension View {
    /// A menu of `menuItems`, each a `Button` with a text label or a `Divider` between them, that a right-click on this
    /// view opens at the pointer,
    /// as the Mac's context menu does: its top on the row under the pointer and its left edge in the pointer's column,
    /// or its bottom on the row over the pointer where there's no room under, moved left only as far as it needs to
    /// stay on the screen and above what `safeAreaInset` takes. Each item shows its `.keyboardShortcut` in bold before
    /// its title, a destructive one's title takes `.menuColors`' destructive ink, and the item you're on takes their
    /// selection with the tint's bar. A divider is a line in the rule's ink, a column in from each side, that the
    /// pointer, a click and the arrows pass over. Items without keys leave out the keys' column. Opened by the pointer, nothing's selected until the pointer moves onto an item,
    /// or ↓ selects the first and ↑ the last. While it's open it has the keyboard: ↑ and ↓ move, ⏎ chooses, an item's
    /// key chooses it, and ⎋ closes. A click on an item chooses it, and so does releasing a press over it, so a press,
    /// a drag and a release choose in one go. Choosing closes the menu before the item's action runs. A click outside
    /// closes it and goes no further, but to a text field, and a right-click outside opens whatever menu it lands on.
    /// The items are made only while it's open, so a closed menu costs little more than its node.
    public func contextMenu<MenuItems: View>(@ViewBuilder menuItems: @escaping @MainActor () -> MenuItems)
        -> some View {
        ContextMenu(isPresented: nil, indent: 0, content: self, items: menuItems)
    }

    /// A menu as above that the app opens too, as ⏎ on a row does, by setting `isPresented`, which the menu sets
    /// while it's open however it opened. Opened by the app, it hangs under the part of this view that shows,
    /// `indent` columns in, or over it where there's more room there, with its first item selected.
    public func contextMenu<MenuItems: View>(isPresented: Binding<Bool>, indent: Int = 0,
                                             @ViewBuilder menuItems: @escaping @MainActor () -> MenuItems)
        -> some View {
        ContextMenu(isPresented: isPresented, indent: indent, content: self, items: menuItems)
    }
}

/// An item of a menu: a button with a text label.
@MainActor
protocol MenuItem {
    var title: Text { get }
    var role: ButtonRole? { get }
    var shortcut: Key? { get }
    var action: @MainActor () -> Void { get }
}

extension Button: MenuItem where Label == Text {
    var title: Text { label }
}

/// A row of a menu: an item, or a divider, which is only a line.
@MainActor
enum MenuRow {
    case item(any MenuItem)
    case divider

    var item: (any MenuItem)? {
        if case .item(let item) = self { item } else { nil }
    }
}

/// A view with a menu, which takes every key while its menu is open, and which a press outside its menu closes.
@MainActor
protocol MenuPresenting {
    func isOpen(_ node: Node) -> Bool
    func press(_ key: Key, node: Node, tree: ViewTree) -> Bool
    func close(_ node: Node)
    /// The menu's panel while it's open.
    func panel(of node: Node) -> Node?
}

/// What an open context menu keeps: whether it's open, for one the app doesn't bind, where a right-click opened it,
/// and the item ⏎ chooses. A closed one keeps nothing, so each row with a menu costs only its node.
@Observable
@MainActor
final class ContextMenuState {
    var isOpen = false
    var selected: Int?
    /// Where the pointer opened it, or nil where the app did.
    @ObservationIgnored var point: Point?
}

struct ContextMenu<Content: View, Items: View>: View, Primitive, InputHandler, MenuPresenting, Floating {
    var isHitTestable: Bool { true }
    let isPresented: Binding<Bool>?
    let indent: Int
    let content: Content
    /// Makes the items, which only an open menu does.
    let items: @MainActor () -> Items

    func unmount(_ node: Node, from tree: ViewTree) {
        if !tree.openMenus.isEmpty { tree.openMenus.remove(node.id) }
    }

    private func state(of node: Node) -> ContextMenuState {
        if let state = node.cache as? ContextMenuState { return state }
        let state = ContextMenuState()
        node.cache = state
        return state
    }

    private func binding(_ state: ContextMenuState) -> Binding<Bool> {
        isPresented ?? Binding(get: { state.isOpen }, set: { state.isOpen = $0 })
    }

    /// The buttons among the items, and the dividers between them.
    private var rows: [MenuRow] {
        var views: [ChildView] = []
        collect(items(), at: [], into: &views)
        return views.compactMap { child in
            if unwrap(child.view, { $0 as? Divider }) != nil { return .divider }
            return unwrap(child.view) { $0 as? any MenuItem }.map { .item($0) }
        }
    }

    private var menuItems: [any MenuItem] { rows.compactMap(\.item) }

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        collect(content, at: [.first], into: &children)
        guard isOpen(node) else {
            node.cache = nil
            if !tree.openMenus.isEmpty { tree.openMenus.remove(node.id) }
            return
        }
        let state = state(of: node)
        // Opened by the app, it starts on its first item, as a right-click starts on none, and the pointer shows
        // nothing else while it's open, so the popovers it opened close.
        if tree.openMenus.insert(node.id).inserted {
            if state.point == nil { state.selected = 0 }
            tree.hoverIsDue = true
        }
        children.append(ChildView(identity: [.second], view: panel(state, rows: rows, inherited: node.inherited)))
    }

    /// The menu: each item's key and title, and its dividers, in a rounded rule on the menu's fill.
    private func panel(_ state: ContextMenuState, rows: [MenuRow], inherited: Inherited) -> some View {
        let colors = inherited.menuColors, binding = binding(state), items = rows.compactMap(\.item)
        let keys = items.map { $0.shortcut.map(Self.label) ?? "" }
        let keyWidth = keys.map { ColumnWidth.of($0) }.max() ?? 0
        let titleWidth = items.map { ColumnWidth.of($0.title.string) }.max() ?? 0
        // Each row's item, by its index among the items.
        let indices = rows.indices.map { row in rows[row].item.map { _ in rows[..<row].count { $0.item != nil } } }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows.indices, id: \.self) { row in
                if let index = indices[row] {
                    let item = items[index], isOn = index == state.selected
                    let key = keys[index] + String(repeating: " ", count: keyWidth - ColumnWidth.of(keys[index]))
                    let title = item.role == .destructive ? item.title.foregroundStyle(colors.destructive) : item.title
                    Text("\(Text(isOn ? "▌" : " ").foregroundStyle(inherited.tint)) \(Text(keyWidth > 0 ? key + "  " : "").bold())\(title)")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(isOn ? colors.selection : colors.fill)
                        .onTapGesture {
                            binding.wrappedValue = false
                            item.action()
                        }
                        // The pointer moves the one mark the arrows do, as in a Mac menu.
                        .onHover { if $0, state.selected != index { state.selected = index } }
                        .hoverEffectDisabled()
                } else {
                    Divider().foregroundStyle(colors.rule).padding(.horizontal, 1)
                }
            }
        }
        .foregroundStyle(.default)
        .padding(1)
        // Two columns after the longest title, and two between the keys and the titles.
        .frame(width: 2 + (keyWidth > 0 ? keyWidth + 2 : 0) + titleWidth + 2 + 2, alignment: .leading)
        .background {
            Canvas { region in
                let style = region.style.foreground(colors.rule), last = region.size.columns - 1
                let rule = String(repeating: "─", count: max(0, last - 1))
                region.draw("╭\(rule)╮", at: .zero, style: style)
                for row in 1..<max(1, region.size.rows - 1) {
                    region.draw("│", at: Point(column: 0, row: row), style: style)
                    region.draw("│", at: Point(column: last, row: row), style: style)
                }
                region.draw("╰\(rule)╯", at: Point(column: 0, row: region.size.rows - 1), style: style)
            }
        }
        .background(colors.fill)
        // The menu takes the pointer, so what's under it doesn't light through its rule or its dividers.
        .onHover { _ in }
    }

    /// How a menu shows a key: ⏎, ⎋ and the arrows as their symbols, after the symbols of its modifiers.
    private static func label(_ key: Key) -> String {
        var label = ""
        if key.modifiers.contains(.control) { label += "⌃" }
        if key.modifiers.contains(.alt) { label += "⌥" }
        if key.modifiers.contains(.shift) { label += "⇧" }
        if key.modifiers.contains(.super) { label += "⌘" }
        switch key.code {
        case .character(" "): label += "␣"
        case .character(let character): label += String(character)
        case .enter: label += "⏎"
        case .escape: label += "⎋"
        case .tab: label += "⇥"
        case .backspace: label += "⌫"
        case .delete: label += "⌦"
        case .up: label += "↑"
        case .down: label += "↓"
        case .left: label += "←"
        case .right: label += "→"
        default: break
        }
        return label
    }

    // MARK: Layout

    /// The content's nodes and the menu's, which comes last while it's open.
    private func split(_ node: Node) -> (content: ArraySlice<Node>, panel: Node?) {
        guard let last = node.children.last, last.identity == [.second] else { return (node.children[...], nil) }
        return (node.children.dropLast(), last)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Stack.size(ofContent: split(node).content, for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        let (content, panel) = split(node)
        Stack.place(content: content, in: bounds, tree: tree)
        guard let panel else { return }
        tree.float(panel)
        placePanelAgain(of: node, tree: tree)
    }

    /// Places the menu at the pointer that opened it, or under or over the part of the view that shows, within the
    /// room the screen and its insets leave.
    func placePanelAgain(of node: Node, tree: ViewTree) {
        guard let panel = split(node).panel else { return }
        let area = tree.safeArea(around: node)
        var size = tree.size(of: panel, for: ProposedViewSize(columns: nil, rows: nil))
        size = Size(columns: min(size.columns, area.size.columns), rows: min(size.rows, area.size.rows))
        let origin: Point
        if let point = state(of: node).point {
            // Under the pointer's row, or else over it, so the line it opened on stays in sight.
            let fitsUnder = point.row + 1 + size.rows <= area.maxRow, fitsOver = point.row - size.rows >= area.minRow
            origin = Point(column: point.column, row: !fitsUnder && fitsOver ? point.row - size.rows : point.row + 1)
        } else {
            var shown = node.frame
            var ancestor = node.parent
            while let next = ancestor {
                shown = shown.intersection(next.frame)
                ancestor = next.parent
            }
            let below = area.maxRow - shown.maxRow, above = shown.minRow - area.minRow
            let row = size.rows <= below || below >= above ? shown.maxRow : shown.minRow - size.rows
            origin = Point(column: shown.minColumn + indent, row: row)
        }
        let column = max(area.minColumn, min(origin.column, area.maxColumn - size.columns))
        let row = max(area.minRow, min(origin.row, area.maxRow - size.rows))
        tree.place(panel, in: Rect(column: column, row: row, columns: size.columns, rows: size.rows))
    }

    // MARK: Input

    /// A right-click on the view opens its menu where it landed. The menu keeps what the mouse does on it, and
    /// releasing a press over an item chooses it, but for the release of the right-click that opened it, where it
    /// opened.
    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        // The wheel passes every row on its way up, so it's let go before anything else.
        if case .scroll = mouse.action { return .ignored }
        let (content, panel) = split(node)
        if let panel, panel.frame.contains(mouse.position) {
            guard case .release = mouse.action, mouse.position != state(of: node).point else { return .handled }
            // Each row inside the rule is an item or a divider.
            let row = mouse.position.row - panel.frame.minRow - 1, rows = rows
            let isInside = (panel.frame.minColumn + 1..<panel.frame.maxColumn - 1).contains(mouse.position.column)
            if isInside, rows.indices.contains(row), rows[row].item != nil {
                choose(rows[..<row].count { $0.item != nil }, node: node)
            }
            return .handled
        }
        guard mouse.action == .press(.right),
              content.contains(where: { $0.isPlaced && $0.frame.contains(mouse.position) }) else { return .ignored }
        let state = state(of: node)
        state.point = mouse.position
        state.selected = nil
        binding(state).wrappedValue = true
        tree.openMenus.insert(node.id)
        tree.hoverIsDue = true
        tree.retrack(node)
        return .handled
    }

    /// Closes the menu, then does the item at `index`.
    private func choose(_ index: Int, node: Node) {
        let items = menuItems
        guard items.indices.contains(index) else { return }
        close(node)
        items[index].action()
    }

    /// Whether it's open, or opens in the next update.
    func isOpen(_ node: Node) -> Bool {
        isPresented?.wrappedValue ?? (node.cache as? ContextMenuState)?.isOpen ?? false
    }

    func panel(of node: Node) -> Node? { split(node).panel }

    func close(_ node: Node) {
        if let isPresented { isPresented.wrappedValue = false } else { (node.cache as? ContextMenuState)?.isOpen = false }
    }

    /// The menu's keys, while it's open. It keeps every other key, as a Mac menu does, but ⌃C, which ends the app.
    func press(_ key: Key, node: Node, tree: ViewTree) -> Bool {
        let state = state(of: node), items = menuItems
        let shortcuts = Set(items.compactMap(\.shortcut))
        switch key {
        // With nothing selected, ↓ selects the first item and ↑ the last. j and k move too, unless an item takes them.
        case Key(.down),
             Key("j") where !shortcuts.contains(key):
            state.selected = min(state.selected.map { $0 + 1 } ?? 0, max(0, items.count - 1))
        case Key(.up),
             Key("k") where !shortcuts.contains(key):
            state.selected = max(state.selected.map { $0 - 1 } ?? items.count - 1, 0)
        case Key(.enter): if let selected = state.selected { choose(selected, node: node) }
        case Key(.escape): close(node)
        case Key("c", .control):
            close(node)
            return false
        default:
            if let index = items.firstIndex(where: { $0.shortcut == key }) { choose(index, node: node) }
        }
        return true
    }
}

extension ViewTree {
    /// The open menu, which takes the keys.
    var openMenu: (node: Node, menu: any MenuPresenting)? {
        for id in openMenus {
            if let node = nodes[id], let menu = node.primitive as? any MenuPresenting, menu.isOpen(node) {
                return (node, menu)
            }
        }
        return nil
    }

    /// Whether `point` is on an open menu.
    func isOnMenu(_ point: Point) -> Bool {
        openMenus.contains { id in
            guard let node = nodes[id], let menu = node.primitive as? any MenuPresenting else { return false }
            return menu.panel(of: node)?.frame.contains(point) ?? false
        }
    }

    /// Closes the open menus, and returns whether any was.
    func closeMenus() -> Bool {
        var closed = false
        for id in openMenus {
            guard let node = nodes[id], let menu = node.primitive as? any MenuPresenting, menu.isOpen(node) else { continue }
            menu.close(node)
            closed = true
        }
        return closed
    }
}
