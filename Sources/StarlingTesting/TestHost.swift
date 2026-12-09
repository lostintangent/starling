import Starling

/// Renders a view at a size through Starling's real renderer into a `TestTerminal`, so a test can type at it,
/// click it, resize it and read back what a terminal would show, without a terminal.
@MainActor
public final class TestHost {
    public let environment: EnvironmentValues
    /// What a terminal shows after the last update.
    public private(set) var terminal: TestTerminal
    /// Whether the app asked to quit.
    public private(set) var didQuit = false
    private let tree: ViewTree
    private var renderer = Renderer()
    private var output: [UInt8] = []

    /// How long the host has run, on its test clock, which moves only when a test advances it.
    public private(set) var time = Duration.zero

    /// A host whose test clock starts at `wallClock`, in seconds since 1970, for views that follow the wall clock.
    public init<Content: View>(size: Size, colorScheme: ColorScheme = .dark, reduceMotion: Bool = false,
                               capabilities: Capabilities = Capabilities(colorDepth: .truecolor),
                               wallClock: Double = 0,
                               @ViewBuilder content: @escaping @MainActor () -> Content) {
        environment = EnvironmentValues()
        environment.colorScheme = colorScheme
        environment.reduceMotion = reduceMotion
        environment.capabilities = capabilities
        environment.foreground = capabilities.foreground
        environment.background = capabilities.background
        tree = ViewTree(size: size, environment: environment, content: Root(content: content))
        tree.wallClockAtZero = wallClock
        terminal = TestTerminal(size: size)
        terminal.read(Array("\u{1b}[?7l".utf8))
        renderer = Renderer(capabilities: capabilities)
        renderer.synchronizedOutput = true
        environment.quit = EnvironmentValues.Action { [unowned self] in didQuit = true }
        update()
    }

    /// Every row the terminal shows, without the blanks that end each.
    public var screen: String {
        update()
        return terminal.screen
    }

    /// Brings the terminal up to date with whatever changed, as the frame loop does after each burst of events.
    public func update() {
        tree.update()
        output.removeAll(keepingCapacity: true)
        renderer.render(tree.buffer, into: &output)
        terminal.read(output)
    }

    /// Moves the test clock on, drawing each moment the views wait on along the way, as the frame loop would.
    public func advance(by duration: Duration) {
        // Changes made before the clock moves happened now, as the frame loop wakes for them at once.
        update()
        let end = time + duration
        while let deadline = tree.nextDeadline, deadline <= end {
            time = deadline
            tree.advance(to: time)
            update()
        }
        time = end
        tree.advance(to: time)
        update()
    }

    /// When the views next wait on the clock, or nil when nothing moves or waits on time, as at rest.
    public var nextDeadline: Duration? { tree.nextDeadline }

    /// Presses a key, and reports whether a view handled it.
    @discardableResult
    public func press(_ key: Key) -> Bool {
        let handled = tree.handle(key)
        update()
        return handled
    }

    /// Types each character as a key.
    public func type(_ text: String) {
        for character in text { _ = tree.handle(Key(character)) }
        update()
    }

    public func paste(_ text: String) {
        _ = tree.handle(paste: text)
        update()
    }

    public func click(at point: Point) {
        _ = tree.handle(Mouse(.press(.left), at: point))
        _ = tree.handle(Mouse(.release(.left), at: point))
        update()
    }

    public func scroll(_ direction: Mouse.Direction, at point: Point) {
        _ = tree.handle(Mouse(.scroll(direction), at: point))
        update()
    }

    public func resize(to size: Size) {
        tree.resize(to: size)
        terminal.resize(to: size)
        update()
    }

    public func setColorScheme(_ scheme: ColorScheme) {
        environment.colorScheme = scheme
        update()
    }

    /// Changes what the terminal can do, as tmux does when a client on another terminal takes over, and draws every
    /// view again.
    public func setCapabilities(_ capabilities: Capabilities) {
        environment.capabilities = capabilities
        renderer = Renderer(capabilities: capabilities)
        renderer.synchronizedOutput = true
        tree.invalidateAll()
        update()
    }

    public func setFocused(_ isFocused: Bool) {
        environment.isFocused = isFocused
        update()
    }

    /// The host's content, evaluated as a `body`, so what it reads is tracked like any view's.
    private struct Root<Content: View>: View {
        let content: @MainActor () -> Content
        var body: Content { content() }
    }

    /// A picture of what the terminal shows, as SVG in the terminal's colors, for sign-off without a terminal.
    public func svg() -> String {
        update()
        return terminal.svg(foreground: environment.foreground, background: environment.background,
                            colorScheme: environment.colorScheme)
    }
}
