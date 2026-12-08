/// A view made again on a schedule, for what changes with time: a spinner's frame, a shimmer's highlight, or a time
/// that reads "Yesterday". A schedule of motion holds still while the terminal isn't focused and under reduced
/// motion, and nothing on a schedule costs anything between its moments.
public struct TimelineView<Content: View>: View, Primitive {
    public var body: Never { fatalError() }

    let schedule: TimelineSchedule
    let content: (Context) -> Content

    public init(_ schedule: TimelineSchedule, @ViewBuilder content: @escaping (Context) -> Content) {
        self.schedule = schedule
        self.content = content
    }

    public typealias Context = TimelineContext

    func children(of node: Node, into children: inout [ChildView]) {
        let time = ViewTree.current?.time ?? .zero
        node.cache = TimelineState(schedule: schedule, evaluatedAt: time)
        collect(content(TimelineContext(time: time)), at: [], into: &children)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        node.contentSize(for: proposal, in: tree)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) { node.placeContent(in: bounds, tree: tree) }
    func drawsDifferently(from old: any View) -> Bool { false }
    func mount(_ node: Node, in tree: ViewTree) { tree.timelines.insert(node.id) }
    func unmount(_ node: Node, from tree: ViewTree) { tree.timelines.remove(node.id) }
}

/// The moment a `TimelineView`'s content is made for.
public struct TimelineContext: Sendable {
    /// How long the app has run, on the one clock every view shares.
    public let time: Duration
}

/// When a `TimelineView` is made again.
public struct TimelineSchedule: Hashable, Sendable {
    enum Kind: Hashable {
        case periodic(Duration)
        case everyMinute
    }

    let kind: Kind

    /// At each multiple of `interval` on the shared clock, so every view on one interval changes in step. It's motion.
    public static func periodic(by interval: Duration) -> TimelineSchedule {
        TimelineSchedule(kind: .periodic(interval))
    }

    /// Every frame, for motion that moves each one.
    public static let animation = periodic(by: ViewTree.frameInterval)

    /// At the start of each minute on the wall clock, for times. It isn't motion, so it runs unfocused too.
    public static let everyMinute = TimelineSchedule(kind: .everyMinute)

    var isMotion: Bool { kind != .everyMinute }

    /// The first moment after `time` that's on the schedule.
    func next(after time: Duration, wallClockAtZero: Double) -> Duration {
        switch kind {
        case .periodic(let interval):
            return interval * ((time / interval).rounded(.down) + 1)
        case .everyMinute:
            let wall = wallClockAtZero + Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18
            let seconds = ((wall / 60).rounded(.down) + 1) * 60 - wall
            return time + .milliseconds(Int64((seconds * 1000).rounded(.up)))
        }
    }
}

/// What a timeline's node remembers: its schedule, and the moment it was last made for.
final class TimelineState {
    let schedule: TimelineSchedule
    let evaluatedAt: Duration

    init(schedule: TimelineSchedule, evaluatedAt: Duration) {
        self.schedule = schedule
        self.evaluatedAt = evaluatedAt
    }
}
