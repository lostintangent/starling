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

    public init<Content: View>(size: Size, colorScheme: ColorScheme = .dark, reduceMotion: Bool = false,
                               capabilities: Capabilities = Capabilities(colorDepth: .truecolor),
                               @ViewBuilder content: @escaping @MainActor () -> Content) {
        environment = EnvironmentValues()
        environment.colorScheme = colorScheme
        environment.reduceMotion = reduceMotion
        environment.capabilities = capabilities
        environment.foreground = capabilities.foreground
        environment.background = capabilities.background
        tree = ViewTree(size: size, environment: environment, content: Root(content: content))
        terminal = TestTerminal(size: size)
        terminal.read(Array("\u{1b}[?7l".utf8))
        renderer = Renderer(colorDepth: capabilities.colorDepth, synchronizedOutput: true)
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
