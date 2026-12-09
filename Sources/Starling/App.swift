#if canImport(Darwin)
import Darwin
#endif

/// An app that runs in the terminal: its state, and the views its `body` makes of it. Starling runs the loop that
/// turns the terminal's events into frames: it drains every event, routes each, and draws once, and it draws
/// nothing while nothing changes.
@MainActor
public protocol App {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
}

extension App {
    /// Takes over the terminal, runs the app until it quits or the terminal goes, and gives the terminal back.
    public func run(environment: [String: String] = Terminal.environment, reduceMotion: Bool = false) async throws {
        let terminal = try await Terminal.open(environment: environment)
        defer { terminal.close() }
        let loop = FrameLoop(terminal: terminal, content: AppRoot(app: self), reduceMotion: reduceMotion)
        await loop.run()
    }
}

/// The view an app's `body` is evaluated in, so the app's state is tracked like any view's.
struct AppRoot<Root: App>: View {
    let app: Root
    var body: some View { app.body }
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

    init(terminal: Terminal, content: some View, reduceMotion: Bool) {
        self.terminal = terminal
        let environment = EnvironmentValues()
        let capabilities = terminal.capabilities
        environment.capabilities = capabilities
        environment.colorScheme = capabilities.colorScheme ?? .dark
        environment.foreground = capabilities.foreground
        environment.background = capabilities.background
        environment.reduceMotion = reduceMotion
        environment.cellPixels = terminal.cellPixels
        tree = ViewTree(size: terminal.size, environment: environment, content: content)
        renderer = Renderer(capabilities: capabilities)
        output.reserveCapacity(1 << 16)
        start = clock.now
        var now = timespec()
        clock_gettime(CLOCK_REALTIME, &now)
        tree.wallClockAtZero = Double(now.tv_sec) + Double(now.tv_nsec) / 1e9
    }

    func run() async {
        let (wakes, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        tree.onInvalidate { wake.yield() }
        tree.environment.quit = EnvironmentValues.Action { [unowned self] in
            isRunning = false
            wake.yield()
        }
        let terminal = terminal
        tree.environment.suspend = EnvironmentValues.Action { terminal.suspend() }
        let reading = Task { [unowned self] in
            for await event in terminal.events {
                events.append(event)
                wake.yield()
            }
            isRunning = false
            wake.yield()
        }
        defer {
            reading.cancel()
            timer?.cancel()
        }
        draw()
        schedule(wake)
        for await _ in wakes {
            let now = start.duration(to: clock.now)
            if let deadline = timerDeadline, deadline <= now { timerDeadline = nil }
            tree.advance(to: now)
            let pending = events
            events.removeAll(keepingCapacity: true)
            for event in pending { handle(event) }
            guard isRunning else { break }
            draw()
            schedule(wake)
        }
    }

    /// Sets the one timer the loop keeps, for the next moment the views wait on, or clears it when none do.
    private func schedule(_ wake: AsyncStream<Void>.Continuation) {
        let deadline = tree.nextDeadline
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
            tree.environment.isFocused = isFocused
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
        case .capabilities(let capabilities):
            tree.environment.capabilities = capabilities
            // How images draw may have changed, and the terminal may not have the ones sent, so it all draws again.
            renderer = Renderer(capabilities: capabilities)
            tree.invalidateAll()
        }
    }

    private func draw() {
        tree.update()
        output.removeAll(keepingCapacity: true)
        renderer.render(tree.buffer, into: &output)
        if !output.isEmpty { terminal.write(output) }
    }
}
