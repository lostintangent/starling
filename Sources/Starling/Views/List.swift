import Darwin
import Observation

/// Rows down the page that scroll. A list builds and lays out only the rows around where it shows, so a list of
/// thousands costs what its visible rows cost. A `ForEach` in it makes a row of each element without building the
/// rows that don't show. The wheel scrolls it, and `.scrollPosition` lets the app read and move where it is.
///
/// While the view it's in has the keyboard, Page Up and Page Down, and Space, scroll a list with rows out of view a page
/// of its height less a line. A list with a selection steps it instead: ↑, ↓, j and k to the next row that can be
/// selected, which `.selectionDisabled` keeps a row from being, and the page keys a page along. A click selects a row
/// that doesn't take the click itself. The list scrolls the least that shows the selection whenever it changes, and
/// each row draws whether it's the one selected, as the app knows.
///
/// A row's selection value is its `.tag`, through an `if` or `else` around it too, and a `ForEach` row's is always its
/// `id`, so a list of data needs no tags, and finding the selected row among thousands builds none of them.
public struct List<Content: View>: View, Primitive, InputHandler {
    var isHitTestable: Bool { true }
    let content: Content
    var selection: ListSelection?

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public init<Data, ID, Row: View>(_ data: Data, id: KeyPath<Data.Element, ID>,
                                     @ViewBuilder rowContent: @escaping (Data.Element) -> Row)
        where Content == ForEach<Data, ID, Row> {
        content = ForEach(data, id: id, content: rowContent)
    }

    public init<Data, Row: View>(_ data: Data, @ViewBuilder rowContent: @escaping (Data.Element) -> Row)
        where Data.Element: Identifiable, Content == ForEach<Data, Data.Element.ID, Row> {
        content = ForEach(data, content: rowContent)
    }

    public init<SelectionValue: Hashable>(selection: Binding<SelectionValue?>, @ViewBuilder content: () -> Content) {
        self.content = content()
        self.selection = ListSelection(selection)
    }

    public init<Data, ID, Row: View>(
        _ data: Data, id: KeyPath<Data.Element, ID>, selection: Binding<ID?>,
        @ViewBuilder rowContent: @escaping (Data.Element) -> Row) where Content == ForEach<Data, ID, Row> {
        content = ForEach(data, id: id, content: rowContent)
        self.selection = ListSelection(selection)
    }

    public init<Data, Row: View>(
        _ data: Data, selection: Binding<Data.Element.ID?>, @ViewBuilder rowContent: @escaping (Data.Element) -> Row)
        where Data.Element: Identifiable, Content == ForEach<Data, Data.Element.ID, Row> {
        content = ForEach(data, content: rowContent)
        self.selection = ListSelection(selection)
    }

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        let state = node.cache as? ListState ?? ListState()
        node.cache = state
        let rows = Rows(content)
        state.count = rows.count
        // Until the list is laid out it doesn't know its height, so it builds as many rows as the screen could show.
        let viewport = state.viewport ?? tree.environment.size.rows
        state.builtFor = viewport
        guard rows.count > 0 else { return }
        let position = node.inherited.scrollPosition?.object ?? state.position
        if let selection {
            let selected = selection.id()
            if selected != state.selected, let selected { position.scrollTo(id: selected) }
            state.selected = selected
        }
        let anchor = rows.index(of: position.id, near: state.anchorIndex) ?? 0
        state.anchorIndex = anchor
        let center = switch position.request {
        case .edge(.top): 0
        case .edge(.bottom): rows.count - 1
        case .id(let id): rows.index(of: id, near: anchor) ?? anchor
        case .lines(let lines): anchor + lines
        case nil: position.isAtEnd ? rows.count - 1 : anchor
        }
        // Every row takes at least a line, so a viewport of rows on either side covers whatever shows.
        let first = max(0, center - viewport - 1), last = min(rows.count, max(0, center) + viewport + 2)
        for index in first..<last { children.append(rows.row(at: index)) }
        state.window = first..<last
    }

    func inherit(_ inherited: inout Inherited) { inherited.axis = .vertical }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        if let columns = proposal.columns, let rows = proposal.rows { return Size(columns: columns, rows: rows) }
        let size = Stack.sizes(of: node.children, axis: .vertical, spacing: 0, for: proposal, in: tree).size
        return Size(columns: proposal.columns ?? size.columns, rows: proposal.rows ?? size.rows)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        let state = node.cache as? ListState ?? ListState()
        node.cache = state
        state.viewport = bounds.size.rows
        // A list taller than the rows it built for builds again.
        if bounds.size.rows > state.builtFor { tree.invalidate(node) }
        guard !node.children.isEmpty else { return }
        let rows = node.children
        let heights = rows.map { tree.size(of: $0, for: ProposedViewSize(columns: bounds.size.columns, rows: nil)).rows }
        var starts = [0]
        for height in heights { starts.append(starts.last! + height) }
        let total = starts.last!, viewport = bounds.size.rows
        let position = node.inherited.scrollPosition?.object ?? state.position
        func index(of id: AnyHashable?) -> Int? {
            id.flatMap { id in rows.firstIndex { $0.identity == [.id(id)] } }
        }
        // The line of the window at the top of the viewport.
        let anchor = index(of: position.id)
        var top = anchor.map { starts[$0] + position.offset } ?? 0
        var isAtEnd = position.isAtEnd
        let settledTop = top
        switch position.request {
        case .edge(.top): (top, isAtEnd) = (-total, false)
        case .edge(.bottom): isAtEnd = true
        case .lines(let lines): (top, isAtEnd) = (top + lines, false)
        case .id(let id):
            if let target = index(of: id) {
                // The row comes into view by the least scroll.
                if starts[target] < top { top = starts[target] }
                if starts[target + 1] > top + viewport { top = starts[target + 1] - viewport }
                isAtEnd = false
            }
        case nil: break
        }
        if isAtEnd { top = total - viewport }
        // The list never scrolls above its first row, or leaves space below its last.
        let reachesEnd = state.window.upperBound == state.count, reachesStart = state.window.lowerBound == 0
        if reachesEnd { top = min(top, total - viewport) }
        if reachesStart { top = max(top, 0) }
        state.overflows = !(reachesStart && reachesEnd && total <= viewport)
        // While every row fits, the list keeps to the end it was at, so one that starts short and grows stays at its
        // top unless it was following its end.
        isAtEnd = reachesEnd && (total <= viewport ? isAtEnd : top >= total - viewport)
        // What shows springs toward where the list is scrolled, in whole rows, as a page does. The wheel's steps land
        // at once, since the hand is already the motion, and so do a move farther than the viewport, a list's first
        // layout, and a moment without motion.
        let moved = anchor == nil ? 0 : top - settledTop
        let jumps = tree.isMotionPaused || abs(moved) > viewport || !state.isLaidOut || position.landsAtOnce
        state.isLaidOut = true
        if moved != 0 { state.scroll.retarget(by: moved, at: tree.time, jumps: jumps) }
        let lag = state.scroll.displacement(at: tree.time)
        // The spring moves the rows it built, which it needn't build again.
        if lag != 0 { tree.requestPlacing(for: node) }
        let shown = top + lag
        for (row, child) in rows.enumerated() {
            tree.place(child, in: Rect(column: bounds.minColumn, row: bounds.minRow + starts[row] - shown,
                                       columns: bounds.size.columns, rows: heights[row]))
        }
        let first = starts.lastIndex { $0 <= top }.map { min($0, rows.count - 1) } ?? 0
        guard case .id(let id) = rows[first].identity.last else { return }
        position.settle(id: id, offset: top - starts[first], isAtEnd: isAtEnd)
    }

    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard let state = node.cache as? ListState else { return .ignored }
        switch mouse.action {
        case .scroll(let direction) where direction == .up || direction == .down:
            (node.inherited.scrollPosition?.object ?? state.position).scroll(by: direction == .up ? -3 : 3,
                                                                              landsAtOnce: true)
        case .press(.left):
            guard let selection, let row = node.children.first(where: { $0.frame.contains(mouse.position) }),
                  case .id(let id)? = row.identity.last, Self.isSelectable(row.view) else { return .ignored }
            selection.select(id)
        default:
            return .ignored
        }
        return .handled
    }

    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard let state = node.cache as? ListState else { return .ignored }
        let page = max(1, (state.viewport ?? 2) - 1)
        // A list with nothing out of view has no pages, so the page keys go on to what's around it.
        let isPageKey = key == Key(.pageDown) || key == Key(.pageUp) || key == Key(" ")
        if isPageKey, !state.overflows { return .ignored }
        guard let selection else {
            let position = node.inherited.scrollPosition?.object ?? state.position
            switch key {
            case Key(.pageDown), Key(" "): position.scroll(by: page)
            case Key(.pageUp): position.scroll(by: -page)
            default: return .ignored
            }
            return .handled
        }
        let step = switch key {
        case Key(.down), Key("j"): 1
        case Key(.up), Key("k"): -1
        case Key(.pageDown): page
        case Key(.pageUp): -page
        default: 0
        }
        guard step != 0 else { return .ignored }
        if let id = Self.row(stepping: step, from: selection.id(), in: Rows(content), node: node, state: state) {
            selection.select(id)
        }
        return .handled
    }

    /// The row a step from the selection lands on: the next that can be selected, or for a page, the one that many
    /// lines along or the nearest before it. From no selection, the first going down and the last going up. Nil keeps
    /// the selection where it is, as at either end.
    private static func row(stepping step: Int, from selected: AnyHashable?, in rows: Rows, node: Node,
                            state: ListState) -> AnyHashable? {
        let direction = step > 0 ? 1 : -1
        let isSelectable = { (index: Int) in Self.isSelectable(rows.row(at: index).view) }
        guard let current = selected.flatMap({ rows.index(of: $0, near: state.anchorIndex) }) else {
            return stride(from: direction > 0 ? 0 : rows.count - 1, through: direction > 0 ? rows.count - 1 : 0,
                          by: direction).first(where: isSelectable).map(rows.id(at:))
        }
        // A row laid out has its height, and one that isn't counts a line.
        func height(_ index: Int) -> Int {
            let id = rows.id(at: index)
            return node.children.first { $0.identity == [.id(id)] }?.frame.size.rows ?? 1
        }
        var index = current, lines = 0
        while lines < abs(step), index + direction >= 0, index + direction < rows.count {
            index += direction
            lines += max(1, height(index))
        }
        if let found = stride(from: index, through: direction > 0 ? rows.count - 1 : 0, by: direction)
            .first(where: { $0 != current && isSelectable($0) }) {
            return rows.id(at: found)
        }
        return stride(from: index, to: current, by: -direction).first(where: isSelectable).map(rows.id(at:))
    }

    /// A row lights under the pointer unless the list may not select it.
    func lightsRow(_ row: Node) -> Bool { Self.isSelectable(row.view) }

    /// Whether a list may select a row, which `.selectionDisabled` says, through the modifiers and the `if` around it.
    static func isSelectable(_ view: any View) -> Bool {
        !(unwrap(view) { ($0 as? any SelectionDisabling)?.isSelectionDisabled } ?? false)
    }

    func mount(_ node: Node, in tree: ViewTree) { tree.controls.insert(node.id) }
    func unmount(_ node: Node, from tree: ViewTree) { tree.controls.remove(node.id) }
}

/// A list's selection, as the ids of its rows.
struct ListSelection {
    let id: @MainActor () -> AnyHashable?
    let select: @MainActor (AnyHashable) -> Void

    init<Value: Hashable>(_ binding: Binding<Value?>) {
        id = { binding.wrappedValue.map { AnyHashable($0) } }
        select = { if let value = $0.base as? Value { binding.wrappedValue = value } }
    }
}

extension View {
    /// Keeps a list's selection off this row, as off a heading, while `isDisabled`.
    public func selectionDisabled(_ isDisabled: Bool = true) -> some View {
        SelectionDisabled(isSelectionDisabled: isDisabled, content: self)
    }
}

struct SelectionDisabled<Content: View>: View, Modifier, SelectionDisabling, Stateless {
    let isSelectionDisabled: Bool
    let content: Content
}

extension SelectionDisabled: @MainActor Equatable where Content: Equatable {}

@MainActor
protocol SelectionDisabling {
    var isSelectionDisabled: Bool { get }
}

/// What a list knows from its last layout: its height, and which of its rows it built.
@MainActor
final class ListState {
    /// The list's height when it was last laid out.
    var viewport: Int?
    /// Where the row at the list's top was among its rows, where a search for it starts next time.
    var anchorIndex = 0
    /// The height the list built its rows for.
    var builtFor = 0
    var window = 0..<0
    var count = 0
    /// Where the list is scrolled when the app doesn't hold its position.
    let position = ScrollPosition()
    /// The selection the list last showed, so it scrolls to show a new one once.
    var selected: AnyHashable?
    /// Whether some of its rows are out of view, so it has pages to move through.
    var overflows = false
    var isLaidOut = false
    /// How far what shows trails where the list is scrolled.
    var scroll = ScrollSpring()
}

/// A critically damped spring for scrolling, which settles in about 0.2 s and keeps its speed when its target moves.
struct ScrollSpring {
    /// How far what shows is from the target, in lines, and how fast that changes, when the spring was last moved.
    private var start = 0.0
    private var velocity = 0.0
    private var time = Duration.zero
    private static let stiffness = 30.0

    /// Moves the target by `lines`, so what shows starts that much farther from it.
    mutating func retarget(by lines: Int, at now: Duration, jumps: Bool) {
        if jumps {
            (start, velocity) = (0, 0)
            return
        }
        let (position, speed) = state(at: now)
        (start, velocity, time) = (position - Double(lines), speed, now)
    }

    /// How many whole lines what shows is from the target, which is 0 once the spring has settled.
    func displacement(at now: Duration) -> Int {
        let (position, speed) = state(at: now)
        return abs(position) < 0.5 && abs(speed) < 1 ? 0 : Int(position.rounded())
    }

    private func state(at now: Duration) -> (position: Double, velocity: Double) {
        let t = max(0, (now - time) / .seconds(1))
        let omega = Self.stiffness, decay = exp(-omega * t), b = velocity + omega * start
        return ((start + b * t) * decay, (velocity - omega * b * t) * decay)
    }
}

/// Where a list is scrolled: the row at its top and how many of that row's lines are above the top, or its end, where
/// it stays as rows arrive. The app moves it with `scrollTo` and `scroll(by:)`, and the list settles it as it lays out.
@Observable
@MainActor
public final class ScrollPosition {
    /// The id of the row at the top of the list.
    public private(set) var id: AnyHashable?
    /// How many of that row's lines are above the top.
    public private(set) var offset = 0
    /// Whether the list shows its last row, and keeps showing it as rows arrive.
    public private(set) var isAtEnd: Bool
    /// A move the list makes when it next lays out.
    private(set) var request: Request?
    /// Whether that move lands at once, as the wheel's do, rather than springing there.
    @ObservationIgnored private(set) var landsAtOnce = false

    enum Request: Equatable {
        case edge(VerticalEdge)
        case id(AnyHashable)
        case lines(Int)
    }

    public init(edge: VerticalEdge = .top) {
        isAtEnd = edge == .bottom
        request = .edge(edge)
    }

    /// Scrolls the least that brings the row with `id` into view.
    public func scrollTo(id: some Hashable) {
        (request, landsAtOnce) = (.id(AnyHashable(id)), false)
    }

    public func scrollTo(edge: VerticalEdge) {
        (request, landsAtOnce) = (.edge(edge), false)
    }

    /// Scrolls by lines, down for a positive number.
    public func scroll(by lines: Int) {
        scroll(by: lines, landsAtOnce: false)
    }

    /// Scrolls by lines, landing at once where `landsAtOnce`, as the wheel does, or else springing there.
    func scroll(by lines: Int, landsAtOnce: Bool) {
        if case .lines(let pending) = request {
            request = .lines(pending + lines)
            self.landsAtOnce = self.landsAtOnce || landsAtOnce
        } else {
            (request, self.landsAtOnce) = (.lines(lines), landsAtOnce)
        }
    }

    func settle(id: AnyHashable, offset: Int, isAtEnd: Bool) {
        if request != nil { request = nil }
        landsAtOnce = false
        if self.id != id { self.id = id }
        if self.offset != offset { self.offset = offset }
        if self.isAtEnd != isAtEnd { self.isAtEnd = isAtEnd }
    }
}

/// An object compared by identity, for a value that holds one and is equal only where they're the same object.
struct Reference<Object: AnyObject>: Equatable {
    let object: Object
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.object === rhs.object }
}

extension View {
    /// Lets the app read and move where a list inside is scrolled.
    public func scrollPosition(_ position: ScrollPosition) -> some View {
        Inherit(.scrollPosition(Reference(object: position)), content: self)
    }
}

/// A list's rows, flattened from its content. A `ForEach` stands for its elements without building their views
/// until a row is wanted, and any other view is a row of its own.
@MainActor
struct Rows {
    private enum Segment {
        case view(AnyHashable, any View)
        case lazy(any LazyRows)
    }

    private var segments: [Segment] = []
    private(set) var count = 0

    init(_ content: some View) {
        gather(content, at: [])
    }

    private mutating func gather(_ view: any View, at path: [IdentityPart]) {
        if let rows = view as? any LazyRows {
            segments.append(.lazy(rows))
            count += rows.count
        } else if let list = view as? any ViewList {
            for element in list.elements(at: path) { gather(element.view, at: element.identity) }
        } else {
            // A row tagged for selection is known by its tag, and any other by where it is.
            segments.append(.view(tag(of: view) ?? AnyHashable(path), view))
            count += 1
        }
    }

    func row(at index: Int) -> ChildView {
        var index = index
        for segment in segments {
            switch segment {
            case .view(let id, let view):
                if index == 0 { return ChildView(identity: [.id(id)], view: view) }
                index -= 1
            case .lazy(let rows):
                if index < rows.count { return ChildView(identity: [.id(rows.id(at: index))], view: rows.view(at: index)) }
                index -= rows.count
            }
        }
        fatalError("A list has no row at \(index).")
    }

    /// The index of the row with `id`, searched for outward from `hint`, since a row a list looks for is usually near
    /// where it was.
    func index(of id: AnyHashable?, near hint: Int = 0) -> Int? {
        guard let id, count > 0 else { return nil }
        let hint = min(max(0, hint), count - 1)
        for distance in 0..<count {
            let before = hint - distance, after = hint + distance
            if before < 0, after >= count { break }
            if before >= 0, self.id(at: before) == id { return before }
            if distance > 0, after < count, self.id(at: after) == id { return after }
        }
        return nil
    }

    /// The id of the row at `index`.
    func id(at index: Int) -> AnyHashable {
        var index = index
        for segment in segments {
            switch segment {
            case .view(let id, _):
                if index == 0 { return id }
                index -= 1
            case .lazy(let rows):
                if index < rows.count { return rows.id(at: index) }
                index -= rows.count
            }
        }
        fatalError("A list has no row at \(index).")
    }
}

/// Rows a list can count and name without building their views.
@MainActor
protocol LazyRows {
    var count: Int { get }
    func id(at index: Int) -> AnyHashable
    func view(at index: Int) -> any View
}

extension ForEach: LazyRows {
    var count: Int { data.count }

    private func element(at index: Int) -> Data.Element {
        data[data.index(data.startIndex, offsetBy: index)]
    }

    func id(at index: Int) -> AnyHashable { AnyHashable(element(at: index)[keyPath: id]) }
    func view(at index: Int) -> any View { content(element(at: index)) }
}
