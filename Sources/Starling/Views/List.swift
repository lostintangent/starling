#if canImport(Darwin)
import Darwin
#endif
import Observation

/// Rows down the page that scroll. A list builds and lays out only the rows around where it shows, so a list of
/// thousands costs what its visible rows cost. A `ForEach` in it makes a row of each element without building the
/// rows that don't show. The wheel scrolls it, and `.scrollPosition` lets the app read and move where it is.
public struct List<Content: View>: View, Primitive, InputHandler {
    public var body: Never { fatalError() }

    let content: Content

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

    func children(of node: Node, into children: inout [ChildView]) {
        let state = node.cache as? ListState ?? ListState()
        node.cache = state
        let rows = Rows(content)
        state.count = rows.count
        // Until the list is laid out it doesn't know its height, so it builds as many rows as the screen could show.
        let viewport = state.viewport ?? EnvironmentValues.current.size.rows
        state.builtFor = viewport
        guard rows.count > 0 else { return }
        let position = node.inherited.scrollPosition ?? state.position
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
        let position = node.inherited.scrollPosition ?? state.position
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
        isAtEnd = reachesEnd && top >= total - viewport
        // What shows springs toward where the list is scrolled, in whole rows. A move farther than the viewport, a
        // list's first layout, or a moment without motion jumps.
        let moved = anchor == nil ? 0 : top - settledTop
        let jumps = tree.isMotionPaused || abs(moved) > viewport || !state.isLaidOut
        state.isLaidOut = true
        if moved != 0 { state.scroll.retarget(by: moved, at: tree.time, jumps: jumps) }
        let lag = state.scroll.displacement(at: tree.time)
        if lag != 0 { tree.requestFrame(for: node) }
        let shown = top + lag
        for (row, child) in rows.enumerated() {
            tree.place(child, in: Rect(column: bounds.minColumn, row: bounds.minRow + starts[row] - shown,
                                       columns: bounds.size.columns, rows: heights[row]))
        }
        let first = starts.lastIndex { $0 <= top }.map { min($0, rows.count - 1) } ?? 0
        guard case .id(let id) = rows[first].identity.last else { return }
        position.settle(id: id, offset: top - starts[first], isAtEnd: isAtEnd)
    }

    func drawsDifferently(from old: any View) -> Bool { false }

    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard case .scroll(let direction) = mouse.action, direction == .up || direction == .down,
              let state = node.cache as? ListState else { return .ignored }
        (node.inherited.scrollPosition ?? state.position).scroll(by: direction == .up ? -3 : 3)
        return .handled
    }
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

    enum Request: Equatable {
        case edge(VerticalEdge)
        case id(AnyHashable)
        case lines(Int)
    }

    public enum VerticalEdge: Hashable, Sendable {
        case top, bottom
    }

    public init(edge: VerticalEdge = .top) {
        isAtEnd = edge == .bottom
        request = .edge(edge)
    }

    /// Scrolls the least that brings the row with `id` into view.
    public func scrollTo(id: some Hashable) {
        request = .id(AnyHashable(id))
    }

    public func scrollTo(edge: VerticalEdge) {
        request = .edge(edge)
    }

    /// Scrolls by lines, down for a positive number.
    public func scroll(by lines: Int) {
        if case .lines(let pending) = request { request = .lines(pending + lines) } else { request = .lines(lines) }
    }

    func settle(id: AnyHashable, offset: Int, isAtEnd: Bool) {
        if request != nil { request = nil }
        if self.id != id { self.id = id }
        if self.offset != offset { self.offset = offset }
        if self.isAtEnd != isAtEnd { self.isAtEnd = isAtEnd }
    }
}

extension View {
    /// Lets the app read and move where a list inside is scrolled.
    public func scrollPosition(_ position: ScrollPosition) -> some View {
        Scrolled(position: position, content: self)
    }
}

struct Scrolled<Content: View>: View, Primitive {
    let position: ScrollPosition
    let content: Content

    func children(into children: inout [ChildView]) { collect(content, at: [], into: &children) }
    func inherit(_ inherited: inout Inherited) { inherited.scrollPosition = position }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        node.contentSize(for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) { node.placeContent(in: bounds, tree: tree) }
    func drawsDifferently(from old: any View) -> Bool { false }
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
        } else if let identified = view as? any IdentifiedView {
            segments.append(.view(identified.id, view))
            count += 1
        } else if let list = view as? any ViewList {
            for element in list.elements(at: path) { gather(element.view, at: element.identity) }
        } else {
            segments.append(.view(AnyHashable(path), view))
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
            for index in [hint - distance, hint + distance] where index >= 0 && index < count && (distance > 0 || index == hint) {
                if self.id(at: index) == id { return index }
            }
            if hint - distance < 0, hint + distance >= count { break }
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
    func index(of id: AnyHashable) -> Int?
}

extension ForEach: LazyRows {
    var count: Int { data.count }

    private func element(at index: Int) -> Data.Element {
        data[data.index(data.startIndex, offsetBy: index)]
    }

    func id(at index: Int) -> AnyHashable { AnyHashable(element(at: index)[keyPath: id]) }
    func view(at index: Int) -> any View { content(element(at: index)) }

    func index(of target: AnyHashable) -> Int? {
        guard let target = target.base as? ID else { return nil }
        return data.firstIndex { $0[keyPath: id] == target }.map { data.distance(from: data.startIndex, to: $0) }
    }
}
