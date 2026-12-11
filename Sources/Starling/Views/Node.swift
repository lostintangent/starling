import Observation

/// A view as Starling keeps it from frame to frame: its latest value, its children, the frame it was placed in, its
/// cached sizes, and whether what it read has changed since it was last evaluated.
@MainActor
final class Node {
    let id: Int
    var view: any View {
        // A node's views are all of one type, so only a primitive's is cast again.
        didSet { if primitive != nil { primitive = view as? any Primitive } }
    }
    /// The view as a primitive, cast once whenever the view changes rather than whenever it's laid out or drawn.
    private(set) var primitive: (any Primitive)?
    /// Where the node sits among its siblings, by position, branch or id.
    let identity: [IdentityPart]
    let viewType: ObjectIdentifier
    /// Whether the view stands for several, as a list row's `if` does, which become its children.
    let isList: Bool
    let depth: Int
    /// The node's parent, which outlives it while it's mounted. It's unowned, since a weak reference would give every
    /// node a side table and slow every retain in a traversal.
    unowned(unsafe) var parent: Node?
    var children: [Node] = []
    /// What the node's ancestors pass down: the style text draws in, and text's line limit and truncation.
    var inherited: Inherited
    var frame = Rect(column: 0, row: 0, columns: 0, rows: 0)
    var isPlaced = false
    /// Whether the node floats over the views around it, as a popover's panel does: drawn last, hit first, and
    /// clipped only by the screen.
    var isFloating = false
    /// Whether the node must be evaluated again, because something it read changed.
    var isInvalid = true
    /// Whether the node's cached sizes are out of date.
    var needsLayout = true
    var sizes: [(proposal: ProposedViewSize, size: Size)] = []
    /// The sizes the node had before its content changed this frame, which tell whether its ancestors must move.
    var staleSizes: [(proposal: ProposedViewSize, size: Size)] = []
    /// When its sizes were last measured afresh, as the tree counts measuring, so a parent measured before its child
    /// changed knows to measure again.
    var measuredAt = 0
    /// The layout pass that last placed the node.
    var placedInPass = 0
    /// Whether it or a node inside it changed since it was last placed, so its children are placed again even where
    /// it stays.
    var needsPlacing = true
    /// What a primitive keeps between frames, such as a text's wrapped lines or a list's row heights.
    var cache: Any?
    /// Counts the node's tracked evaluations, so a change to what an earlier one read is ignored.
    var generation = 0
    /// Counts the values the node's parent has given it, so what a primitive derives from its value, such as a
    /// text's lines, holds until the value changes.
    var version = 0
    /// Whether a change to what the node read will invalid it. Until one does, evaluating the node for another reason
    /// reads without tracking, so registrations don't pile up on models that rarely change.
    var isTracked = false
    /// What ends the node's tracking when it's tracked again or goes, made when it's first tracked.
    var lease: TrackingLease?
    /// Whether it's the view lit under the pointer.
    var isHovered = false

    init(id: Int, view: any View, identity: [IdentityPart], parent: Node?, inherited: Inherited) {
        self.id = id
        self.view = view
        self.identity = identity
        viewType = ObjectIdentifier(type(of: view))
        self.parent = parent
        depth = (parent?.depth ?? -1) + 1
        self.inherited = inherited
        primitive = view as? any Primitive
        isList = primitive == nil && view is any ViewList
    }
}

/// A part of a node's identity among its siblings.
enum IdentityPart: Hashable {
    case index(Int)
    case first, second
    case id(AnyHashable)
}

/// A view inside a primitive, with its identity among its siblings.
struct ChildView {
    var identity: [IdentityPart]
    var view: any View
}

/// What a node's ancestors pass down to it.
struct Inherited: Equatable {
    /// The style text draws in, before its own styles apply.
    var style = Style.plain
    var lineLimit: Int?
    /// The lines text takes at least, blank where it needs fewer.
    var minimumLines = 0
    var truncationMode = Text.TruncationMode.tail
    /// The axis of the stack a node is in, which a spacer and a divider follow.
    var axis: Axis?
    var scrollPosition: Reference<ScrollPosition>?
    /// How much of its own colors a node shows, the rest the terminal's background, under `.opacity` or a dim.
    var opacity = 1.0
    /// The opacity an image shows, which a dim holds at its dimmed end, since each step is an image of its own to send.
    var imageOpacity = 1.0
    /// Where a shimmer's highlight is, for the text inside it.
    var shimmer: Shimmer?
    /// Whether the mouse passes over the node, as it does over what a drawer dims.
    var isInert = false
    /// Whether the node is inside the view that has the keyboard.
    var hasFocus = false
    /// The focus of the nearest `.focused` view around the node, and whether every other focus's view around that
    /// one has the keyboard, which a view inside them needs too.
    var focusOwner: ObjectIdentifier?
    var isFocusHeld = true
    /// What the controls inside draw with: the tint that marks where you are, the quieter ink of labels and hints, and
    /// a menu's surfaces.
    var tint = Color.default
    var secondary = Color.default
    var menuColors = MenuColors()
    /// The fill of what's selected in a text editor, or the default for inverse.
    var textSelection = Color.default
    var textFieldStyle = TextFieldStyle.automatic
    /// The width of the labels' column in the form the node is a row of, or nil outside a form's rows.
    var formLabelWidth: Int?
    /// How far a view lit under the pointer mixes the surface toward the ink, which `.hoverHighlight` sets, and
    /// whether `.hoverEffectDisabled` keeps it from lighting.
    var hoverAmount: Double?
    var isHoverDisabled = false
    /// Whether the node is inside the view lit under the pointer, and whether that view fills, which only it does.
    var isHovered = false
    var isLit = false
}

/// A view Starling lays out and draws itself, rather than composing others in a `body`.
@MainActor
protocol Primitive: View where Body == Never {
    /// Adds the views inside this one, which become the node's children.
    func children(into children: inout [ChildView])
    /// Adds the views inside this one, for a primitive whose children depend on its node, such as a list's rows.
    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView])
    /// Changes what this node's children inherit.
    func inherit(_ inherited: inout Inherited)
    /// Changes what this node's children inherit, for a primitive that keeps what it passes down on its node.
    func inherit(_ inherited: inout Inherited, from node: Node)
    /// The node's size for a proposal: by default its content's, one child's or its children's stacked down the page.
    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size
    /// Places the node's children within its bounds: by default as its content is sized.
    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree)
    /// Draws what this node shows itself, beneath its children.
    func draw(_ node: Node, in region: Region)
    /// Whether this value draws differently from `old`, the node's last value. Only a view that draws something
    /// itself does.
    func drawsDifferently(from old: any View) -> Bool
    func mount(_ node: Node, in tree: ViewTree)
    func unmount(_ node: Node, from tree: ViewTree)
    /// Whether the mouse stops at this view: one that draws something, such as text or a fill, or takes the mouse
    /// over its whole frame, such as a list. The empty space in a stack or around a spacer lets the mouse through to
    /// what's under it, as in SwiftUI.
    var isHitTestable: Bool { get }
    /// Whether evaluating it reads nothing a change could make stale, as a leaf that holds only its own value, so
    /// it's evaluated without tracking what it reads.
    var readsNothing: Bool { get }
    /// The priority a stack offers this view space in, or nil to take its one child's, as a modifier does.
    var layoutPriority: Double? { get }
    /// Whether the pointer lights it, as what `.onTapGesture` makes tappable, and whether it hears the pointer come
    /// and go, as `.onHover` does, which `pointer(isOver:)` tells it.
    var lightsUnderPointer: Bool { get }
    var followsPointer: Bool { get }
    func pointer(isOver: Bool)
    /// Whether the pointer lights `row`, one of its children, as a list's selectable rows.
    func lightsRow(_ row: Node) -> Bool
}

extension Primitive {
    public var body: Never { fatalError("A primitive view has no body.") }
    func children(into children: inout [ChildView]) {}
    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) { self.children(into: &children) }
    func inherit(_ inherited: inout Inherited) {}
    func inherit(_ inherited: inout Inherited, from node: Node) { inherit(&inherited) }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        node.contentSize(for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) { node.placeContent(in: bounds, tree: tree) }
    func draw(_ node: Node, in region: Region) {}
    func drawsDifferently(from old: any View) -> Bool { false }
    func mount(_ node: Node, in tree: ViewTree) {}
    func unmount(_ node: Node, from tree: ViewTree) {}
    var isHitTestable: Bool { false }
    var readsNothing: Bool { false }
    var layoutPriority: Double? { nil }
    var lightsUnderPointer: Bool { false }
    var followsPointer: Bool { false }
    func pointer(isOver: Bool) {}
    func lightsRow(_ row: Node) -> Bool { false }
}

/// A primitive that wraps one view, its content, such as padding, a frame or a style.
@MainActor
protocol Modifier: Primitive {
    associatedtype Content: View
    var content: Content { get }
}

extension Modifier {
    func children(into children: inout [ChildView]) { collect(content, at: [], into: &children) }
}

/// A primitive that reads nothing itself while it's evaluated, only gathering its content, as a stack or a padding
/// does. It's evaluated without tracking what it reads unless gathering its content runs the app's code. A primitive
/// that reads state must not be one, or a change to that state wouldn't evaluate it again.
@MainActor
protocol Stateless: Primitive {
    associatedtype Content: View
    var content: Content { get }
}

extension Stateless {
    var readsNothing: Bool { !runsAppCode(gathering: content) }
}

extension Node {
    /// The size of a node's content: its one child's, or its children's stacked down the page.
    func contentSize(for proposal: ProposedViewSize, in tree: ViewTree) -> Size {
        Stack.size(ofContent: children[...], for: proposal, in: tree)
    }

    func placeContent(in bounds: Rect, tree: ViewTree) { Stack.place(content: children[...], in: bounds, tree: tree) }
}

/// Gathers the views a view holds, flattening tuples, conditions, optionals and `ForEach` into a list.
@MainActor
func collect(_ view: any View, at path: [IdentityPart], into children: inout [ChildView]) {
    if let list = view as? any ViewList {
        for element in list.elements(at: path) { collect(element.view, at: element.identity, into: &children) }
    } else {
        children.append(ChildView(identity: path, view: view))
    }
}

/// What `match` finds first in `view` or the views it wraps: through modifiers, and through an `if`, an optional or
/// anything else that stands for one view, so a row's `.tag` or `.selectionDisabled` counts wherever it's put.
@MainActor
func unwrap<Found>(_ view: any View, _ match: (any View) -> Found?) -> Found? {
    var view = view
    while true {
        if let found = match(view) { return found }
        if let modifier = view as? any Modifier {
            view = modifier.content
        } else if let list = view as? any ViewList, case let elements = list.elements(at: []), elements.count == 1 {
            view = elements[0].view
        } else {
            return nil
        }
    }
}

/// Whether gathering `view` into a primitive's children runs the app's code, as a `ForEach` making its rows does,
/// which may read state.
@MainActor
func runsAppCode(gathering view: any View) -> Bool { (view as? any ViewList)?.runsAppCode ?? false }

/// A view that stands for a list of views, rather than one.
@MainActor
protocol ViewList {
    /// The views it holds, one level down, each with its identity.
    func elements(at path: [IdentityPart]) -> [ChildView]
    /// Whether making them runs the app's code.
    var runsAppCode: Bool { get }
}

extension EmptyView: ViewList {
    func elements(at path: [IdentityPart]) -> [ChildView] { [] }
    var runsAppCode: Bool { false }
}

extension TupleView: ViewList {
    var runsAppCode: Bool {
        for view in repeat each content {
            if Starling.runsAppCode(gathering: view) { return true }
        }
        return false
    }

    func elements(at path: [IdentityPart]) -> [ChildView] {
        var elements: [ChildView] = []
        for view in repeat each content {
            elements.append(ChildView(identity: path + [.index(elements.count)], view: view))
        }
        return elements
    }
}

extension ConditionalView: ViewList {
    var runsAppCode: Bool {
        switch choice {
        case .first(let view): Starling.runsAppCode(gathering: view)
        case .second(let view): Starling.runsAppCode(gathering: view)
        }
    }

    func elements(at path: [IdentityPart]) -> [ChildView] {
        switch choice {
        case .first(let view): [ChildView(identity: path + [.first], view: view)]
        case .second(let view): [ChildView(identity: path + [.second], view: view)]
        }
    }
}

extension Optional: ViewList where Wrapped: View {
    var runsAppCode: Bool { map { Starling.runsAppCode(gathering: $0) } ?? false }

    func elements(at path: [IdentityPart]) -> [ChildView] {
        map { [ChildView(identity: path + [.first], view: $0)] } ?? []
    }
}

extension ForEach: ViewList {
    var runsAppCode: Bool { true }

    func elements(at path: [IdentityPart]) -> [ChildView] {
        data.map { ChildView(identity: path + [.id(AnyHashable($0[keyPath: id]))], view: content($0)) }
    }
}

extension Identified: ViewList {
    var runsAppCode: Bool { Starling.runsAppCode(gathering: content) }

    func elements(at path: [IdentityPart]) -> [ChildView] { [ChildView(identity: path + [.id(id)], view: content)] }
}

/// Whether two views are equal values of one `Equatable` type. A container or modifier is `Equatable` when what it
/// holds is, so a row that hasn't changed skips its subtree.
func areEqual(_ lhs: any View, _ rhs: any View) -> Bool {
    guard let lhs = lhs as? any Equatable else { return false }
    return lhs.isEqual(to: rhs)
}

extension Equatable {
    fileprivate func isEqual(to other: Any) -> Bool {
        guard let other = other as? Self else { return false }
        return self == other
    }
}

/// What ends a node's Observation tracking. Observation keeps a tracking registered with everything it read until one
/// of them changes, which for what rarely changes, such as the focus, is never, so a node tracked again for each new
/// value its parent gives it would pile them up. Each tracking also reads the lease, and ending the lease ends it.
final class TrackingLease: Observable, Sendable {
    private let registrar = ObservationRegistrar()
    /// What a tracking reads, which only stands for the lease.
    var term: Int { 0 }

    func read() { registrar.access(self, keyPath: \.term) }
    func end() { registrar.willSet(self, keyPath: \.term) }
}
