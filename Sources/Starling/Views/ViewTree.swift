import Observation
import Synchronization

/// The nodes of a view and the buffer they draw on. Each update evaluates only the nodes whose reads changed,
/// lays out only what they moved, and draws only the cells they cover, so a frame where nothing changed does nothing.
@MainActor
package final class ViewTree {
    package let buffer: Buffer
    package let environment: EnvironmentValues
    let invalidations = Invalidations()
    /// Where the pointer last was, the view it lights, and whether the wheel moved what's under it.
    var pointer: Point?
    var hovered: Node?
    var needsHoverAgain = false
    /// Whether the pointer moved on or off a popover that opens on hover, or one of its moments came.
    var hoverIsDue = false
    private(set) var root: Node!
    private(set) var nodes: [Int: Node] = [:]
    /// The nodes that may take the keyboard.
    var focusTargets: Set<Int> = []
    /// The controls shown, text editors and selecting lists, which a focused view gives keys to first.
    var controls: Set<Int> = []
    /// The popovers a press outside them may close.
    var dismissibles: Set<Int> = []
    /// The views whose context menu is open, or opens in the next update, which takes the keys. Kept as they open and
    /// close, so input with no menu open asks nothing of the views that have one.
    var openMenus: Set<Int> = []
    /// The node a drag started on, which keeps the mouse until the button comes up, and where the drag started.
    var mouseCapture: (node: Int, start: Point)?
    /// The nodes that float over the rest, in the order they appeared, which draw last and take clicks first.
    private(set) var floating: Set<Int> = []
    /// The terminal's title and whether its progress indicator shows, as the views on screen set them.
    var titles = TerminalClaims<String>()
    var progress = TerminalClaims<Bool>()
    /// The notifications that have appeared, posted or not, so each posts at most once.
    private var notified: Set<String> = []
    private var nextID = 0
    private var damage: [Rect] = []

    package init(size: Size, environment: EnvironmentValues, content: some View) {
        buffer = Buffer(size: size)
        self.environment = environment
        environment.size = size
        root = Node(id: nextID, view: content, identity: [], parent: nil, inherited: Inherited())
        nextID += 1
        nodes[root.id] = root
        invalidNodes.append(root)
        damage.append(buffer.bounds)
    }

    /// Calls `wake` when something a node read changes, from whatever thread changed it.
    package func onInvalidate(_ wake: @escaping @Sendable () -> Void) {
        invalidations.setWake(wake)
    }

    package func resize(to size: Size) {
        guard size != buffer.size else { return }
        hover(at: nil)
        buffer.resize(to: size)
        environment.size = size
        root.needsLayout = true
        placesEverything = true
        damage = [buffer.bounds]
    }

    /// Marks every node invalid, for a change every view may read, such as the color scheme.
    package func invalidateAll() {
        for node in nodes.values { invalidate(node) }
        damage = [buffer.bounds]
    }

    /// Whether something a view read changed since the last update, rather than time passing.
    package var hasPendingChanges: Bool { invalidations.isPending }

    /// Whether something changed that the next update would bring the buffer up to date with.
    package var needsUpdate: Bool {
        invalidations.isPending || !invalidNodes.isEmpty || root.needsLayout || !changed.isEmpty || !damage.isEmpty
            || hoverIsDue
    }

    /// Brings the buffer up to date, and returns whether there was anything to do.
    @discardableResult
    package func update() -> Bool {
        Self.current = self
        // What the pointer opens or closes draws in this frame.
        settleHovering()
        var didWork = false
        // Laying out can move what a view reads, as a list settles where it's scrolled, so a few passes let the frame
        // settle before it draws.
        for _ in 0..<4 {
            for (id, generation) in invalidations.drain() {
                guard let node = nodes[id], node.generation == generation else { continue }
                node.isTracked = false
                invalidate(node)
            }
            guard !invalidNodes.isEmpty || root.needsLayout || !changed.isEmpty else { break }
            didWork = true
            let invalid = invalidNodes.sorted { $0.depth < $1.depth }
            invalidNodes.removeAll(keepingCapacity: true)
            for node in invalid where node.isInvalid && nodes[node.id] === node {
                // A primitive draws what it read, so it draws again. A composite's children say what changed.
                if node.primitive != nil, node.isPlaced { damage(node.frame) }
                evaluate(node, fresh: false)
            }
            layOutChanges()
        }
        // What the wheel scrolled under the pointer lights once it's laid out where it scrolled to.
        if needsHoverAgain {
            needsHoverAgain = false
            if let pointer, hover(at: pointer) {
                didWork = true
                layOutChanges()
            }
        }
        buffer.title = titles.current
        buffer.showsProgress = progress.current ?? false
        let drew = drawDamage() || didWork
        // Change handlers run once the frame is up to date, and what they change draws next.
        let actions = afterUpdate
        afterUpdate.removeAll()
        for action in actions { action() }
        return drew
    }

    /// What change handlers run once the update that saw their changes is done.
    var afterUpdate: [@MainActor () -> Void] = []

    /// Marks a node invalid, for what it read changing or for a reason Observation doesn't see, such as time passing
    /// or a list finding it built too few rows for its height.
    func invalidate(_ node: Node) {
        guard !node.isInvalid else { return }
        node.isInvalid = true
        invalidNodes.append(node)
    }

    /// Marks `node` to evaluate again tracking afresh what it reads, as a change to what it read does, for a view that
    /// starts to read what its last tracking didn't see, as a menu reads the state the right-click opening it makes.
    func retrack(_ node: Node) {
        if node.isTracked { node.lease?.end() }
        node.isTracked = false
        invalidate(node)
    }

    /// The nodes marked invalid since the last pass, which the next evaluates.
    private var invalidNodes: [Node] = []

    // MARK: Time

    /// How long the tree has run, on its host's clock: a continuous clock in a terminal, and a test clock in a test.
    package private(set) var time = Duration.zero
    /// The wall clock's seconds since 1970 when `time` was zero, for schedules that follow the wall clock.
    package var wallClockAtZero = 0.0
    /// The nodes whose schedules invalidate them as time passes.
    var timelines: Set<Int> = []
    /// The nodes that move, and want the next frame: evaluated again, or only placed again.
    private var animating: Set<Int> = []
    private var placing: Set<Int> = []
    /// Whether the next layout places every node, as after a resize, when what a panel floats beside has room to change
    /// though the panel's anchor doesn't move.
    private var placesEverything = false
    /// The tree that last drew, for `Clipboard.copy`, which an app calls from wherever it is.
    static weak var current: ViewTree?
    /// How often a motion that moves every frame draws: 60 times a second.
    nonisolated static let frameInterval = Duration.nanoseconds(16_666_667)

    /// Whether motion holds still: while the terminal's window isn't focused, and always under reduced motion.
    var isMotionPaused: Bool { environment.reduceMotion || !environment.isFocused }

    /// Evaluates `node` again on the next frame, for a node that's moving.
    func requestFrame(for node: Node) {
        animating.insert(node.id)
    }

    /// Places `node` again on the next frame without evaluating it, for one whose children move while nothing they
    /// show changes, as a list's rows do while it springs to where it's scrolled.
    func requestPlacing(for node: Node) {
        placing.insert(node.id)
    }

    /// Moves the tree's time on, invalidating each node whose schedule has come due.
    package func advance(to time: Duration) {
        self.time = time
        for id in timelines {
            if let node = nodes[id], let deadline = deadline(of: node), deadline <= time { invalidate(node) }
        }
        for id in animating {
            if let node = nodes[id] { invalidate(node) }
        }
        for id in placing where !animating.contains(id) {
            if let node = nodes[id] { contentChanged(node) }
        }
        animating.removeAll()
        placing.removeAll()
        if let deadline = nextHoverDeadline, deadline <= time { hoverIsDue = true }
    }

    /// When the tree next needs a frame for time alone, or nil when nothing it shows moves or waits on the clock.
    package var nextDeadline: Duration? {
        var next = animating.isEmpty && placing.isEmpty ? nil : time + Self.frameInterval
        for id in timelines {
            if let node = nodes[id], let deadline = deadline(of: node) { next = min(next ?? deadline, deadline) }
        }
        if let deadline = nextHoverDeadline { next = min(next ?? deadline, deadline) }
        return next
    }

    private func deadline(of node: Node) -> Duration? {
        guard let state = node.cache as? TimelineState else { return nil }
        if state.schedule.isMotion, isMotionPaused { return nil }
        return state.schedule.next(after: state.evaluatedAt, wallClockAtZero: wallClockAtZero)
    }

    // MARK: Evaluating

    private func evaluate(_ node: Node, fresh: Bool) {
        node.isInvalid = false
        var views: [ChildView] = []
        let produce = {
            EnvironmentValues.current = self.environment
            EnvironmentValues.isEvaluating = true
            defer { EnvironmentValues.isEvaluating = false }
            if let primitive = node.primitive {
                primitive.children(of: node, in: self, into: &views)
            } else if node.isList {
                // A view that stands for several, such as a list row's `if`, holds them as children.
                Starling.collect(node.view, at: [], into: &views)
            } else {
                Starling.collect(node.view.body, at: [], into: &views)
            }
        }
        if node.primitive?.readsNothing ?? false || !fresh && node.isTracked { produce() } else { track(node, produce) }
        reconcile(node, with: views)
        contentChanged(node)
    }

    /// Runs `work` for `node` with Observation tracking what it reads, so a change to any of it dirties the node. It
    /// ends the node's last tracking first, which nothing it read may ever end.
    func track<Result>(_ node: Node, _ work: () -> Result) -> Result {
        if node.isTracked { node.lease?.end() }
        node.generation &+= 1
        node.isTracked = true
        let lease = node.lease ?? TrackingLease()
        node.lease = lease
        let invalidations = invalidations, id = node.id, generation = node.generation
        return withObservationTracking(options: [.willSet]) {
            lease.read()
            return work()
        } onChange: { event in
            guard !event.matches(\TrackingLease.term) else { return }
            invalidations.add(id, generation)
        }
    }

    private func reconcile(_ node: Node, with views: [ChildView]) {
        // A leaf, as most text is, has no children to pass anything to.
        if views.isEmpty, node.children.isEmpty { return }
        var inherited = node.inherited
        node.primitive?.inherit(&inherited, from: node)
        // Most often the children come back as they were, in order, and each keeps its node.
        if views.count == node.children.count {
            var isSame = true
            for (view, child) in zip(views, node.children)
            where view.identity != child.identity || child.viewType != ObjectIdentifier(type(of: view.view)) {
                isSame = false
                break
            }
            if isSame {
                for (view, child) in zip(views, node.children) { update(child, with: view.view, inherited: inherited) }
                return
            }
        }
        var old: [[IdentityPart]: Node] = [:]
        for child in node.children where old.updateValue(child, forKey: child.identity) != nil {
            // Only the first child with an identity is kept, so the others go.
            unmount(child)
        }
        var children: [Node] = []
        children.reserveCapacity(views.count)
        var seen = Set<[IdentityPart]>()
        for var child in views {
            // Two children with one id, as from a ForEach whose ids repeat, are told apart by position.
            if !seen.insert(child.identity).inserted {
                child.identity.append(.index(children.count))
                seen.insert(child.identity)
            }
            if let existing = old.removeValue(forKey: child.identity) {
                if existing.viewType == ObjectIdentifier(type(of: child.view)) {
                    update(existing, with: child.view, inherited: inherited)
                    children.append(existing)
                    continue
                }
                unmount(existing)
            }
            children.append(mount(child, in: node, inherited: inherited))
        }
        for leftover in old.values { unmount(leftover) }
        node.children = children
    }

    /// Gives a node what it inherits again, as when the pointer lights it or leaves it.
    func relight(_ node: Node, inherited: Inherited) {
        update(node, with: node.view, inherited: inherited)
    }

    /// Gives a node a new value from its parent, and evaluates it again unless nothing changed.
    private func update(_ node: Node, with view: any View, inherited: Inherited) {
        let inherited = node.isHovered ? lit(inherited) : inherited
        let inheritanceChanged = inherited != node.inherited
        let isUnchanged = areEqual(node.view, view)
        guard node.isInvalid || inheritanceChanged || !isUnchanged else { return }
        if !isUnchanged { node.version &+= 1 }
        let old = node.view
        node.view = view
        if node.isPlaced, inheritanceChanged || node.primitive?.drawsDifferently(from: old) ?? false {
            damage(node.frame)
        }
        node.inherited = inherited
        evaluate(node, fresh: true)
    }

    private func mount(_ child: ChildView, in parent: Node, inherited: Inherited) -> Node {
        let node = Node(id: nextID, view: child.view, identity: child.identity, parent: parent, inherited: inherited)
        nextID += 1
        nodes[node.id] = node
        node.primitive?.mount(node, in: self)
        evaluate(node, fresh: true)
        return node
    }

    private func unmount(_ node: Node) {
        if node.isPlaced { damage(node.frame) }
        if buffer.cursorOwner == node.id {
            buffer.cursor = nil
            buffer.cursorOwner = nil
        }
        node.primitive?.unmount(node, from: self)
        floating.remove(node.id)
        nodes[node.id] = nil
        if hovered === node { hovered = nil }
        if node.isTracked { node.lease?.end() }
        node.isTracked = false
        node.generation &+= 1
        for child in node.children { unmount(child) }
    }

    // MARK: Layout

    /// The nodes whose content changed this frame, which layout visits shallowest first.
    private var changed: [Node] = []
    private var pass = 0
    /// How many times a node has measured afresh, which orders one node's measuring after another's.
    private var measurings = 0

    /// Notes that a node's content changed, keeping the sizes it had, so layout can tell whether it still fits.
    private func contentChanged(_ node: Node) {
        if !node.needsLayout { node.staleSizes = node.sizes }
        node.needsLayout = true
        changed.append(node)
        var current: Node? = node
        while let next = current, !next.needsPlacing {
            next.needsPlacing = true
            current = next.parent
        }
    }

    /// Lays out what changed. A node that's still every size it was asked for is placed again in its own frame, and
    /// nothing around it moves. One whose size changed asks the same of its parent, and so on up, so a change lays out
    /// only as far as the nearest ancestor whose size holds, such as a pane of a fixed width, and only the root's
    /// change lays out the whole screen. Every change measures its way up before anything's placed, since a view
    /// placed from its ancestors' sizes would otherwise keep whatever size they cached before a change inside them.
    private func layOutChanges() {
        pass &+= 1
        let pending = changed.sorted { $0.depth < $1.depth }
        changed.removeAll(keepingCapacity: true)
        // The sizes kept to compare against are let go once layout is done.
        var compared = pending
        defer { for node in compared { node.staleSizes = [] } }
        var holding: [Node] = []
        for node in pending where !root.needsLayout {
            guard nodes[node.id] === node else { continue }
            // A node that's never been placed is placed by its parent, which changed when it was mounted.
            guard node.isPlaced, node !== root else {
                if node === root { root.needsLayout = true }
                continue
            }
            // A parent that measured the node since it changed has already measured its own way up.
            if !node.needsLayout, let parent = node.parent, parent.measuredAt > node.measuredAt { continue }
            var current = node
            while !holdsItsSizes(current) {
                guard let parent = current.parent, parent.isPlaced else {
                    root.needsLayout = true
                    break
                }
                // A parent measured before its child changed measures again from what its child is now.
                if !parent.needsLayout, parent.measuredAt < current.measuredAt {
                    parent.staleSizes = parent.sizes
                    parent.needsLayout = true
                    compared.append(parent)
                }
                current = parent
            }
            holding.append(current)
        }
        if root.needsLayout {
            // Every ancestor of a change measures again, since one that compares equal wasn't evaluated, and only its
            // cache would otherwise answer for what changed inside it. An ancestor already marked is a change whose
            // own ancestors are marked in turn, or one marked above another change.
            for node in pending where nodes[node.id] === node {
                var current = node.parent
                while let next = current, !next.needsLayout {
                    next.needsLayout = true
                    current = next.parent
                }
            }
            let bounds = buffer.bounds
            _ = size(of: root, for: ProposedViewSize(bounds.size))
            place(root, in: bounds)
            placesEverything = false
        } else {
            holding.sort { $0.depth < $1.depth }
            for node in holding where node.placedInPass != pass { place(node, in: node.frame) }
        }
    }

    /// Whether a node that changed, or whose child did, is still every size it was asked for before.
    private func holdsItsSizes(_ node: Node) -> Bool {
        guard !node.staleSizes.isEmpty else { return false }
        for stale in node.staleSizes where size(of: node, for: stale.proposal) != stale.size { return false }
        return true
    }

    /// The size a node takes for a proposal, from its cache when nothing in it changed.
    func size(of node: Node, for proposal: ProposedViewSize) -> Size {
        let isAfresh = node.needsLayout
        if isAfresh {
            node.sizes.removeAll(keepingCapacity: true)
            node.needsLayout = false
        }
        // Layout's hot paths use loops rather than closures, since a closure formed on the main actor checks its
        // executor each time a standard library function calls it.
        for cached in node.sizes where cached.proposal == proposal { return cached.size }
        // A body of several views stacks them down the page.
        let size = node.primitive?.sizeThatFits(proposal, of: node, in: self) ?? node.contentSize(for: proposal, in: self)
        if node.sizes.count == 8 { node.sizes.removeFirst() }
        node.sizes.append((proposal, size))
        // Counted once its children have measured, so it comes after theirs.
        if isAfresh {
            measurings &+= 1
            node.measuredAt = measurings
        }
        return size
    }

    /// Places a node in `bounds`, damaging where it was and where it goes if they differ.
    /// Posts a notification the first time it appears, if the terminal's window isn't focused.
    func post(_ notification: TerminalNotification) {
        guard notified.insert(notification.id).inserted, !environment.isFocused else { return }
        buffer.notifications.append(notification)
    }

    /// Makes a node float over the views around it.
    func float(_ node: Node) {
        guard !node.isFloating else { return }
        node.isFloating = true
        floating.insert(node.id)
    }

    /// The floating nodes, bottom to top.
    var floatingNodes: [Node] { floating.sorted().compactMap { nodes[$0] } }

    func place(_ node: Node, in bounds: Rect) {
        node.placedInPass = pass
        if !node.isPlaced || node.frame != bounds {
            if node.isPlaced { damage(node.frame) }
            damage(bounds)
            node.frame = bounds
            node.isPlaced = true
        } else if !node.needsPlacing, !placesEverything {
            // Nothing inside changed and it stays where it was, so neither does anything inside it.
            return
        }
        node.needsPlacing = false
        if let primitive = node.primitive {
            primitive.placeSubviews(of: node, in: bounds, tree: self)
        } else {
            node.placeContent(in: bounds, tree: self)
        }
    }

    // MARK: Drawing

    /// The terminal's own ink and fill, as it reported them, or as its light or dark usually are.
    var ink: (UInt8, UInt8, UInt8) { (environment.foreground ?? .default).components(default: environment.colorScheme.ink) }
    var paper: (UInt8, UInt8, UInt8) {
        (environment.background ?? .default).components(default: environment.colorScheme.paper)
    }

    /// The terminal's own ink and fill, whether motion is reduced, and whether images draw as placeholders, which
    /// every view a frame draws reads.
    private struct Drawing {
        let ink: (UInt8, UInt8, UInt8)
        let paper: (UInt8, UInt8, UInt8)
        let reducesMotion: Bool
        let imagePlaceholders: Bool
    }

    func damage(_ rect: Rect) {
        let rect = rect.intersection(buffer.bounds)
        guard !rect.isEmpty else { return }
        damage.append(rect)
    }

    private func drawDamage() -> Bool {
        guard !damage.isEmpty else { return false }
        let floating = floating.isEmpty ? [] : floatingNodes
        let capabilities = environment.capabilities
        let drawing = Drawing(ink: ink, paper: paper, reducesMotion: environment.reduceMotion,
                              imagePlaceholders: capabilities.kittyGraphics || capabilities.inlineImages)
        for rect in Self.merge(damage) {
            buffer.fill(rect)
            draw(root, clip: rect, drawing)
            for node in floating { draw(node, clip: rect, drawing) }
        }
        damage.removeAll(keepingCapacity: true)
        return true
    }

    private func draw(_ node: Node, clip: Rect, _ drawing: Drawing) {
        let visible = node.frame.intersection(clip)
        guard !visible.isEmpty else { return }
        // The view lit under the pointer fills its frame, beneath anything inside it.
        if node.isHovered, node.inherited.isLit { buffer.fill(visible, style: Style(background: node.inherited.style.background)) }
        node.primitive?.draw(node, in: Region(buffer: buffer, bounds: node.frame, clip: visible,
                                              style: node.inherited.style, opacity: node.inherited.opacity,
                                              ink: drawing.ink, paper: drawing.paper,
                                              node: node.id, reducesMotion: drawing.reducesMotion,
                                              imagePlaceholders: drawing.imagePlaceholders))
        for child in node.children where !child.isFloating { draw(child, clip: visible, drawing) }
    }

    /// Joins rectangles that overlap or touch, and joins all of them once there are very many, so a frame draws each
    /// damaged cell once.
    private static func merge(_ rects: [Rect]) -> [Rect] {
        var merged: [Rect] = []
        for rect in rects {
            var current = rect
            var index = 0
            while index < merged.count {
                let other = merged[index]
                let touches = current.minColumn <= other.maxColumn && other.minColumn <= current.maxColumn
                    && current.minRow <= other.maxRow && other.minRow <= current.maxRow
                if touches {
                    current = current.union(other)
                    merged.remove(at: index)
                    index = 0
                } else {
                    index += 1
                }
            }
            merged.append(current)
        }
        // Many small rects, as a screen of spinners makes, draw faster apart than as the one rect that covers them.
        if merged.count > 64 { return [merged.dropFirst().reduce(merged[0]) { $0.union($1) }] }
        return merged
    }
}

/// The nodes whose reads changed, gathered from whatever thread changed them until the frame loop takes them.
final class Invalidations: Sendable {
    private let state = Mutex<(pending: [(id: Int, generation: Int)], wake: (@Sendable () -> Void)?)>(([], nil))

    func setWake(_ wake: @escaping @Sendable () -> Void) {
        state.withLock { $0.wake = wake }
    }

    /// Adds a node whose reads changed, and wakes the loop if it had nothing to take, since a loop with something to
    /// take is already awake or about to be.
    func add(_ id: Int, _ generation: Int) {
        let wake = state.withLock { state in
            let wasEmpty = state.pending.isEmpty
            state.pending.append((id, generation))
            return wasEmpty ? state.wake : nil
        }
        wake?()
    }

    var isPending: Bool { state.withLock { !$0.pending.isEmpty } }
    var count: Int { state.withLock { $0.pending.count } }

    func drain() -> [(id: Int, generation: Int)] {
        state.withLock { state in
            defer { state.pending.removeAll() }
            return state.pending
        }
    }
}
