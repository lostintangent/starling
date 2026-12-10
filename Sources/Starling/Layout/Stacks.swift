/// Views side by side, left to right.
public struct HStack<Content: View>: View, Primitive, Stateless {
    /// A stack's children compete for its space among themselves, so a priority inside doesn't reach past it.
    var layoutPriority: Double? { 0 }

    let alignment: VerticalAlignment
    let spacing: Int
    let content: Content

    public init(alignment: VerticalAlignment = .center, spacing: Int = 0, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    func children(into children: inout [ChildView]) { collect(content, at: [], into: &children) }
    func inherit(_ inherited: inout Inherited) { inherited.axis = .horizontal }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Stack.sizes(of: node.children, axis: .horizontal, spacing: spacing, for: proposal, in: tree).size
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        Stack.place(node.children, axis: .horizontal, spacing: spacing,
                    alignment: Alignment(horizontal: .leading, vertical: alignment), in: bounds, tree: tree)
    }
}

/// Views one above another, top to bottom.
public struct VStack<Content: View>: View, Primitive, Stateless {
    /// A stack's children compete for its space among themselves, so a priority inside doesn't reach past it.
    var layoutPriority: Double? { 0 }

    let alignment: HorizontalAlignment
    let spacing: Int
    let content: Content

    public init(alignment: HorizontalAlignment = .center, spacing: Int = 0, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    func children(into children: inout [ChildView]) { collect(content, at: [], into: &children) }
    func inherit(_ inherited: inout Inherited) { inherited.axis = .vertical }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Stack.sizes(of: node.children, axis: .vertical, spacing: spacing, for: proposal, in: tree).size
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        Stack.place(node.children, axis: .vertical, spacing: spacing,
                    alignment: Alignment(horizontal: alignment, vertical: .top), in: bounds, tree: tree)
    }
}

/// Views on top of one another, the last on top.
public struct ZStack<Content: View>: View, Primitive, Stateless {
    /// A stack's children compete for its space among themselves, so a priority inside doesn't reach past it.
    var layoutPriority: Double? { 0 }

    let alignment: Alignment
    let content: Content

    public init(alignment: Alignment = .center, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.content = content()
    }

    func children(into children: inout [ChildView]) { collect(content, at: [], into: &children) }
    func inherit(_ inherited: inout Inherited) { inherited.axis = nil }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        var size = Size.zero
        for child in node.children {
            let childSize = tree.size(of: child, for: proposal)
            size = Size(columns: max(size.columns, childSize.columns), rows: max(size.rows, childSize.rows))
        }
        return size
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) {
        for child in node.children {
            let size = tree.size(of: child, for: ProposedViewSize(bounds.size))
            tree.place(child, in: Rect(origin: alignment.origin(of: size, in: bounds), size: size))
        }
    }
}

/// Space that grows along its stack's axis to take what the other views leave.
public struct Spacer: View, Primitive, Equatable {
    var readsNothing: Bool { true }
    let minLength: Int

    public init(minLength: Int = 0) {
        self.minLength = minLength
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        guard let axis = node.inherited.axis else {
            return Size(columns: max(minLength, proposal.columns ?? 0), rows: max(minLength, proposal.rows ?? 0))
        }
        return Size(axis, along: max(minLength, proposal[axis] ?? minLength), across: 0)
    }
}

/// A line across its stack: down the rows in a horizontal stack, and across the columns in a vertical one.
public struct Divider: View, Primitive, Equatable {
    var isHitTestable: Bool { true }
    var readsNothing: Bool { true }
    public init() {}

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        node.inherited.axis == .horizontal
            ? Size(columns: 1, rows: proposal.rows ?? 1)
            : Size(columns: proposal.columns ?? 1, rows: 1)
    }

    func draw(_ node: Node, in region: Region) {
        let vertical = node.inherited.axis == .horizontal
        for row in 0..<region.size.rows {
            let line = vertical ? "│" : String(repeating: "─", count: region.size.columns)
            region.draw(line, at: Point(column: 0, row: row))
            if !vertical { break }
        }
    }
}

/// How SwiftUI's stacks share space: each child is offered an even share of what's left, the least flexible first
/// and the highest layout priority before the rest, and takes what it needs. Spacers come last.
@MainActor
enum Stack {
    static func sizes(of children: [Node], axis: Axis, spacing: Int, for proposal: ProposedViewSize,
                      in tree: ViewTree) -> (size: Size, sizes: [Size]) {
        guard !children.isEmpty else { return (.zero, []) }
        let across: Axis = axis == .horizontal ? .vertical : .horizontal
        let spacingTotal = spacing * (children.count - 1)
        var sizes = [Size](repeating: .zero, count: children.count)
        if let available = proposal[axis] {
            var remaining = max(0, available - spacingTotal)
            var offer = proposal
            // When every view fits at the most it could be offered, with room left for the spacers' least, none
            // competes for space: each takes that, and the spacers share what's left.
            offer[axis] = remaining
            var along = 0, spacersLeast = 0, spacerCount = 0
            for index in children.indices {
                if let spacer = children[index].view as? Spacer {
                    spacerCount += 1
                    spacersLeast += spacer.minLength
                } else {
                    sizes[index] = tree.size(of: children[index], for: offer)
                    along += sizes[index][axis]
                }
            }
            if along + spacersLeast <= remaining {
                var left = remaining - along, peers = spacerCount
                func share(_ index: Int) {
                    offer[axis] = left / peers
                    sizes[index] = tree.size(of: children[index], for: offer)
                    left -= sizes[index][axis]
                    peers -= 1
                }
                if spacerCount == 1 {
                    for index in children.indices where children[index].view is Spacer { share(index) }
                } else if spacerCount > 1 {
                    // The spacer that needs the most is offered its share first, as below.
                    let spacers = children.indices.filter { children[$0].view is Spacer }
                    for index in spacers.sorted(by: {
                        (children[$0].view as! Spacer).minLength > (children[$1].view as! Spacer).minLength
                    }) { share(index) }
                }
            } else {
                for index in children.indices where children[index].view is Spacer {
                    sizes[index] = tree.size(of: children[index], for: offer)
                }
                var smallest = [Int](repeating: 0, count: children.count)
                var flexibility = [Int](repeating: 0, count: children.count)
                offer[axis] = 0
                for index in children.indices {
                    smallest[index] = tree.size(of: children[index], for: offer)[axis]
                    flexibility[index] = sizes[index][axis] - smallest[index]
                }
                // Spacers take only what the other views leave, so they're offered space last.
                let priorities = children.map { $0.view is Spacer ? -Double.infinity : $0.layoutPriority }
                let order = children.indices.sorted {
                    priorities[$0] != priorities[$1] ? priorities[$0] > priorities[$1] : flexibility[$0] < flexibility[$1]
                }
                // A child of higher priority leaves the others at least their smallest sizes, so each priority
                // reserves the smallest sizes of every child below it.
                var below = smallest.reduce(0, +), first = 0
                while first < order.count {
                    var end = first
                    while end < order.count, priorities[order[end]] == priorities[order[first]] {
                        below -= smallest[order[end]]
                        end += 1
                    }
                    var peers = end - first
                    for index in order[first..<end] {
                        offer[axis] = max(0, (remaining - below) / peers)
                        sizes[index] = tree.size(of: children[index], for: offer)
                        remaining -= sizes[index][axis]
                        peers -= 1
                    }
                    first = end
                }
            }
        } else {
            for (index, child) in children.enumerated() { sizes[index] = tree.size(of: child, for: proposal) }
        }
        var along = spacingTotal, thickness = 0
        for size in sizes {
            along += size[axis]
            thickness = max(thickness, size[across])
        }
        return (Size(axis, along: along, across: thickness), sizes)
    }

    /// The size of a view's content: its one child's, or its children's stacked down the page, as a body of several
    /// views is.
    static func size(ofContent children: ArraySlice<Node>, for proposal: ProposedViewSize, in tree: ViewTree) -> Size {
        if children.count == 1 { return tree.size(of: children[children.startIndex], for: proposal) }
        return sizes(of: Array(children), axis: .vertical, spacing: 0, for: proposal, in: tree).size
    }

    static func place(content children: ArraySlice<Node>, in bounds: Rect, tree: ViewTree) {
        if children.count == 1 { return tree.place(children[children.startIndex], in: bounds) }
        place(Array(children), axis: .vertical, spacing: 0, alignment: .topLeading, in: bounds, tree: tree)
    }

    static func place(_ children: [Node], axis: Axis, spacing: Int, alignment: Alignment, in bounds: Rect,
                      tree: ViewTree) {
        let sizes = sizes(of: children, axis: axis, spacing: spacing, for: ProposedViewSize(bounds.size), in: tree).sizes
        var position = axis == .horizontal ? bounds.minColumn : bounds.minRow
        for (child, size) in zip(children, sizes) {
            var origin = alignment.origin(of: size, in: bounds)
            if axis == .horizontal { origin.column = position } else { origin.row = position }
            tree.place(child, in: Rect(origin: origin, size: size))
            position += size[axis] + spacing
        }
    }
}

extension Node {
    /// The layout priority a stack gives this node, which `.layoutPriority` sets on it or on the view it wraps.
    var layoutPriority: Double {
        var node = self
        while true {
            if let priority = node.primitive?.layoutPriority { return priority }
            guard node.children.count == 1 else { return 0 }
            node = node.children[0]
        }
    }
}

extension HStack: @MainActor Equatable where Content: Equatable {}
extension VStack: @MainActor Equatable where Content: Equatable {}
extension ZStack: @MainActor Equatable where Content: Equatable {}
