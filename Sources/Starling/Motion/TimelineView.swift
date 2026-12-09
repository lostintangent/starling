import Foundation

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
        let state = node.cache as? TimelineState ?? TimelineState(schedule: schedule)
        state.schedule = schedule
        state.evaluatedAt = time
        node.cache = state
        let date = Date(timeIntervalSince1970: (ViewTree.current?.wallClockAtZero ?? 0) + time / .seconds(1))
        collect(content(TimelineContext(time: time, date: date)), at: [], into: &children)
    }

    func mount(_ node: Node, in tree: ViewTree) { tree.timelines.insert(node.id) }
    func unmount(_ node: Node, from tree: ViewTree) { tree.timelines.remove(node.id) }
}

/// The moment a `TimelineView`'s content is made for.
public struct TimelineContext: Sendable {
    /// How long the app has run, on the one clock every view shares.
    public let time: Duration
    /// The moment on the wall clock, which a test clock moves too.
    public let date: Date
}

/// When a `TimelineView` is made again.
public struct TimelineSchedule: Hashable, Sendable {
    enum Kind: Hashable {
        case periodic(Duration)
        case everyMinute
        case explicit([Date])
    }

    let kind: Kind

    /// At each multiple of `interval` on the shared clock, so every view on one interval changes in step. It's motion.
    public static func periodic(by interval: Duration) -> TimelineSchedule {
        TimelineSchedule(kind: .periodic(interval))
    }

    /// At the start of each minute on the wall clock, for times. It isn't motion, so it runs unfocused too.
    public static let everyMinute = TimelineSchedule(kind: .everyMinute)

    /// At each of `dates` on the wall clock, such as a second after something began, and never between or after.
    /// It isn't motion, so it runs unfocused too.
    public static func explicit(_ dates: some Sequence<Date>) -> TimelineSchedule {
        TimelineSchedule(kind: .explicit(dates.sorted()))
    }

    var isMotion: Bool {
        if case .periodic = kind { true } else { false }
    }

    /// The first moment after `time` that's on the schedule, or nil when none is left.
    func next(after time: Duration, wallClockAtZero: Double) -> Duration? {
        switch kind {
        case .periodic(let interval):
            return interval * ((time / interval).rounded(.down) + 1)
        case .everyMinute:
            let wall = wallClockAtZero + time / .seconds(1)
            let seconds = ((wall / 60).rounded(.down) + 1) * 60 - wall
            return time + .milliseconds(Int64((seconds * 1000).rounded(.up)))
        case .explicit(let dates):
            // Compared as deadlines, a moment that's come doesn't come again.
            for date in dates {
                let milliseconds = ((date.timeIntervalSince1970 - wallClockAtZero) * 1000).rounded(.up)
                if Duration.milliseconds(Int64(milliseconds)) > time { return .milliseconds(Int64(milliseconds)) }
            }
            return nil
        }
    }
}

/// What a timeline's node remembers: its schedule, and the moment it was last made for.
final class TimelineState {
    var schedule: TimelineSchedule
    var evaluatedAt = Duration.zero

    init(schedule: TimelineSchedule) {
        self.schedule = schedule
    }
}
