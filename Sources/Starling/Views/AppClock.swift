import Synchronization

/// The clock an app's views share, which `@Environment(\.clock)` reads: how long the app has run, on the terminal's
/// continuous clock, or in a test, on the test's own, which `TestHost` moves. A task waits on it as
/// `try await clock.sleep(for: .milliseconds(500))`, which starts waiting where it's called, before the task first
/// suspends, so a test's clock can't pass a moment a task was about to wait for.
public struct AppClock: Clock {
    /// A moment, as how long the app had run by then.
    public struct Instant: InstantProtocol {
        let offset: Duration

        public func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        public func duration(to other: Instant) -> Duration { other.offset - offset }
        public static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    enum Source: Sendable {
        case continuous(start: ContinuousClock.Instant)
        case manual(ManualTime)
    }

    let source: Source

    /// The app's clock from `start`, the moment it began.
    init(start: ContinuousClock.Instant) {
        source = .continuous(start: start)
    }

    /// A clock that moves only as `time` does, for a test.
    package init(_ time: ManualTime) {
        source = .manual(time)
    }

    public var now: Instant {
        switch source {
        case .continuous(let start): Instant(offset: start.duration(to: .now))
        case .manual(let time): Instant(offset: time.now)
        }
    }

    public var minimumResolution: Duration {
        switch source {
        case .continuous: ContinuousClock().minimumResolution
        case .manual: .zero
        }
    }

    public nonisolated(nonsending) func sleep(until deadline: Instant, tolerance: Duration? = nil) async throws {
        switch source {
        case .continuous(let start):
            try await ContinuousClock().sleep(until: start.advanced(by: deadline.offset), tolerance: tolerance)
        case .manual(let time):
            try await time.sleep(until: deadline.offset)
        }
    }

    public nonisolated(nonsending) func sleep(for duration: Duration, tolerance: Duration? = nil) async throws {
        try await sleep(until: now.advanced(by: duration), tolerance: tolerance)
    }
}

/// A clock's time that moves only when it's told to, as a test's does, waking each task that sleeps until a moment
/// it passes.
package final class ManualTime: Sendable {
    private struct Sleeper {
        let id: Int
        let deadline: Duration
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Duration.zero
        var sleepers: [Sleeper] = []
        /// The sleeps cancelled before they began waiting.
        var cancelled: Set<Int> = []
        var nextID = 0
    }

    private let state = Mutex(State())

    package init() {}

    package var now: Duration { state.withLock { $0.now } }

    /// The first moment a task sleeps until.
    package var nextDeadline: Duration? { state.withLock { $0.sleepers.map(\.deadline).min() } }

    nonisolated(nonsending) func sleep(until deadline: Duration) async throws {
        let id = state.withLock { state in
            state.nextID += 1
            return state.nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let isCancelled: Bool? = state.withLock { state in
                    if state.cancelled.remove(id) != nil { return true }
                    if deadline <= state.now { return false }
                    state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return nil
                }
                switch isCancelled {
                case true: continuation.resume(throwing: CancellationError())
                case false: continuation.resume()
                default: break
                }
            }
        } onCancel: {
            let sleeper = state.withLock { state -> Sleeper? in
                guard let index = state.sleepers.firstIndex(where: { $0.id == id }) else {
                    state.cancelled.insert(id)
                    return nil
                }
                return state.sleepers.remove(at: index)
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves the time on to `time`, waking each task whose moment has come, earliest first.
    package func advance(to time: Duration) {
        let due = state.withLock { state -> [Sleeper] in
            state.now = max(state.now, time)
            let now = state.now
            let due = state.sleepers.filter { $0.deadline <= now }.sorted { $0.deadline < $1.deadline }
            state.sleepers.removeAll { $0.deadline <= now }
            return due
        }
        for sleeper in due { sleeper.continuation.resume() }
    }
}
