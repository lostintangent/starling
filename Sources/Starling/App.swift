import Darwin
import Foundation

/// An app that runs in the terminal: its state, and the views its `body` makes of it. Starling runs the loop that
/// turns the terminal's events into frames: it drains every event, routes each, and draws once, it draws nothing
/// while nothing changes, and it draws a burst of changes at most once a frame interval.
@MainActor
public protocol App {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
}

extension App {
    /// Makes the app with `make`, takes over the terminal, runs the app until it quits or the terminal goes, and
    /// gives the terminal back, however it ends. An app that can't be made throws, with the terminal as it was, so
    /// the shell shows why. SIGTERM, or SIGHUP as a terminal's closing window sends, ends the run too, so the caller
    /// can save what it holds before the process exits. Starling gives it a second, then ends the process as the
    /// signal would have. After `quitKeepingScreen`, the terminal stays on the app's screen, and a Starling app run
    /// next, by this process again or by the program it execs, takes that screen over.
    ///
    /// With `opensEarly`, the terminal opens while `make` runs, off the main actor, which hides the probe's round
    /// trip to the terminal behind making the app. Then `make` mustn't print, since the terminal is already taken.
    public static func run(environment: [String: String] = ProcessInfo.processInfo.environment,
                           reduceMotion: Bool = false, opensEarly: Bool = false,
                           make: @MainActor () async throws -> Self) async throws {
        let opening = opensEarly ? Task.detached { try await Terminal.open(environment: environment) } : nil
        let app: Self
        do {
            app = try await make()
        } catch {
            try? await opening?.value.close()
            throw error
        }
        let terminal = if let opening { try await opening.value } else { try await Terminal.open(environment: environment) }
        let loop = FrameLoop(terminal: terminal, content: AppRoot(app: app), reduceMotion: reduceMotion)
        defer { terminal.close(keepingScreen: loop.keepsScreen) }
        await loop.run()
    }
}

/// The view an app's `body` is evaluated in, so the app's state is tracked like any view's.
struct AppRoot<Root: App>: View {
    let app: Root
    var body: some View { app.body }
}

/// The main thread's quality of service, which is user-interactive while a person's input and the frames that follow it
/// draw, as a GUI app's main thread is, so on a busy Mac they stay on the performance cores. Half a second after the
/// last input it goes back to what it was, so motion that runs alone, as a shimmer does, takes no more energy.
struct InputPriority {
    /// How long the frames after a person's input keep their priority, as a list's spring settles.
    static let hold = Duration.milliseconds(500)
    /// Swift's priority for user-interactive QoS, which `TaskPriority` doesn't name.
    static let userInteractive = TaskPriority(rawValue: UInt8(QOS_CLASS_USER_INTERACTIVE.rawValue))
    private let resting = qos_class_self()
    private var lastInput: Duration?

    var isRaised: Bool { lastInput != nil }

    /// Notes a wake of the loop at `now`, which brought a person's input or didn't, and sets the thread's QoS to suit.
    mutating func wake(at now: Duration, withInput: Bool) {
        let wasRaised = isRaised
        if withInput {
            lastInput = now
        } else if let lastInput, now - lastInput > Self.hold {
            self.lastInput = nil
        }
        guard isRaised != wasRaised else { return }
        pthread_set_qos_class_self_np(isRaised ? QOS_CLASS_USER_INTERACTIVE : resting, 0)
    }
}

/// When a frame draws. What the terminal reports, a key above all, draws at once, and so does time's motion. Changes
/// the app made draw at once while the frames for them stay within a budget, a few at a time and 120 a second over
/// time, as fast as a display shows them, and otherwise when the budget has room again. So a few events together,
/// as a status change that comes on two streams is, draw without waiting, a steady stream of events waits 8 ms at
/// most, inside the 16 ms a server event has to draw in, and a burst from a server costs at most 120 frames a second
/// however many events it brings.
package struct FramePacing {
    /// How many frames of changes may draw at once after a quiet moment.
    package static let burst = 3.0
    /// How often the budget gains room for a frame.
    package static let interval = Duration.seconds(1) / 120
    /// The frames the budget has room for, which refills by one each interval up to `burst`.
    private var room = FramePacing.burst
    private var refilled = Duration.zero

    package init() {}

    /// The soonest a frame may draw changes the app made, waiting at `now`.
    package func nextFrame(at now: Duration) -> Duration {
        let room = room(at: now)
        return room >= 1 ? now : now + Self.interval * (1 - room)
    }

    package mutating func drew(at time: Duration) {
        room = room(at: time) - 1
        refilled = time
    }

    private func room(at time: Duration) -> Double {
        min(Self.burst, room + (time - refilled) / Self.interval)
    }
}

/// The frame loop: events in, one frame out.
@MainActor
final class FrameLoop {
    private let terminal: Terminal
    private let tree: ViewTree
    private var renderer: Renderer
    private var output: [UInt8] = []
    private var events: [Event] = []
    private var isRunning = true
    private let clock = ContinuousClock()
    private let start: ContinuousClock.Instant
    /// The wake for the next moment the views wait on, which exists only while something moves or waits on time.
    private var timer: Task<Void, Never>?
    private var timerDeadline: Duration?
    private var pacing = FramePacing()
    /// When the changes waiting draw, if pacing holds them.
    private var frameDeadline: Duration?
    /// Whether the app ended keeping its screen, for a program that takes the terminal over at once.
    private(set) var keepsScreen = false
    private var priority = InputPriority()

    init(terminal: Terminal, content: some View, reduceMotion: Bool) {
        self.terminal = terminal
        let environment = EnvironmentValues()
        let probe = terminal.probe
        environment.capabilities = probe.capabilities
        environment.colorScheme = probe.colorScheme ?? .dark
        environment.foreground = probe.foreground
        environment.background = probe.background
        environment.reduceMotion = reduceMotion
        environment.cellPixels = terminal.cellPixels
        tree = ViewTree(size: terminal.size, environment: environment, content: content)
        renderer = Renderer(capabilities: probe.capabilities)
        output.reserveCapacity(1 << 16)
        start = clock.now
        // The views' clock reads the time the tree does.
        environment.clock = AppClock(start: start)
        var now = timespec()
        clock_gettime(CLOCK_REALTIME, &now)
        tree.wallClockAtZero = Double(now.tv_sec) + Double(now.tv_nsec) / 1e9
    }

    func run() async {
        let (wakes, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        tree.onInvalidate { wake.yield() }
        tree.environment.quit = { [unowned self] in
            isRunning = false
            wake.yield()
        }
        tree.environment.quitKeepingScreen = { [unowned self] in
            keepsScreen = true
            isRunning = false
            wake.yield()
        }
        let terminal = terminal
        tree.environment.copy = { terminal.copy($0) }
        tree.environment.runInTerminal = { await terminal.run($0) }
        // The loop can go before the reading does, once its run ends, as when the app runs again after an exec fails.
        // A person's input reaches the loop at their input's priority.
        let reading = Task(priority: InputPriority.userInteractive) { [weak self] in
            for await event in terminal.events {
                guard let self else { return }
                events.append(event)
                wake.yield()
            }
            self?.isRunning = false
            wake.yield()
        }
        defer {
            reading.cancel()
            timer?.cancel()
        }
        draw(at: .zero)
        schedule(wake)
        for await _ in wakes {
            await settle()
            let now = start.duration(to: clock.now)
            if let deadline = timerDeadline, deadline <= now { timerDeadline = nil }
            tree.advance(to: now)
            let pending = events
            events.removeAll(keepingCapacity: true)
            priority.wake(at: now, withInput: pending.contains(where: \.isInput))
            for event in pending { handle(event) }
            guard isRunning else { break }
            let frame = pending.isEmpty && tree.hasPendingChanges ? pacing.nextFrame(at: now) : now
            if frame <= now {
                draw(at: now)
            } else if tree.needsUpdate {
                frameDeadline = frame
            }
            schedule(wake)
        }
        // A screen kept for the next program shows what the app last drew, such as that it's restarting.
        if keepsScreen { draw(at: start.duration(to: clock.now)) }
    }

    /// Lets the work already queued on the main actor run before a frame, such as a store's change reaching the
    /// models that follow it a hop later, so one frame draws it all.
    private func settle() async {
        for _ in 0..<4 {
            let count = tree.invalidations.count
            await Task.yield()
            guard tree.invalidations.count != count else { return }
        }
    }

    /// Sets the one timer the loop keeps, for the next frame pacing holds or moment the views wait on, or clears it
    /// when there's neither.
    private func schedule(_ wake: AsyncStream<Void>.Continuation) {
        let deadline = [tree.nextDeadline, frameDeadline].compactMap(\.self).min()
        guard deadline != timerDeadline else { return }
        timer?.cancel()
        timerDeadline = deadline
        guard let deadline else { return }
        let clock = clock, instant = start.advanced(by: deadline)
        timer = Task {
            try? await Task.sleep(until: instant, clock: clock)
            if !Task.isCancelled { wake.yield() }
        }
    }

    private func handle(_ event: Event) {
        switch event {
        case .key(let key):
            guard !tree.handle(key) else { return }
            // Keys the app leaves alone keep their terminal meanings.
            if key == Key("c", .control) { isRunning = false }
            if key == Key("z", .control) { terminal.suspend() }
        case .mouse(let mouse):
            _ = tree.handle(mouse)
        case .paste(let text):
            _ = tree.handle(paste: text)
        case .focus(let isFocused):
            tree.focus(isFocused)
        case .resize(let size):
            tree.resize(to: size)
            if let pixels = terminal.cellPixels, pixels != tree.environment.cellPixels {
                tree.environment.cellPixels = pixels
            }
        case .colorScheme(let scheme):
            // The terminal's new colors follow, and its background decides once it's known.
            if tree.environment.background == nil { tree.environment.colorScheme = scheme }
        case .colors(let foreground, let background):
            if let foreground { tree.environment.foreground = foreground }
            if let background {
                tree.environment.background = background
                tree.environment.colorScheme = ColorScheme(background: background)
            }
        case .resume:
            renderer.invalidate()
            tree.invalidateAll()
        case .terminate:
            isRunning = false
        case .capabilities(let capabilities):
            tree.environment.capabilities = capabilities
            // How images draw may have changed, and the terminal may not have the ones sent, so it all draws again.
            renderer = Renderer(capabilities: capabilities)
            tree.invalidateAll()
        }
    }

    private func draw(at now: Duration) {
        frameDeadline = nil
        let hasChanges = tree.hasPendingChanges
        if tree.update(), hasChanges { pacing.drew(at: now) }
        output.removeAll(keepingCapacity: true)
        renderer.render(tree.buffer, into: &output)
        if !output.isEmpty { terminal.write(output) }
    }
}
