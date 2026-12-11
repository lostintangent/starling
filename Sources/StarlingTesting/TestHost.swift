import Foundation
import Starling

/// Runs a view at a size into a `TestTerminal`, so a test can type at it, click it, resize it and read back what a
/// terminal would show, without a terminal.
@MainActor
public final class TestHost {
    private let environment: EnvironmentValues
    /// What the terminal showed after the last frame drew. `screen` and `svg()` bring it up to date first, and this
    /// doesn't, so a test can read what has already drawn.
    public private(set) var terminal: TestTerminal
    /// Whether the app asked to quit, and whether it asked to leave its screen showing as it did.
    public private(set) var didQuit = false
    public private(set) var didKeepScreen = false
    private let tree: ViewTree
    /// The time the views' clock reads, which moves with the test clock.
    private let clock = ManualTime()
    private var renderer: Renderer
    /// Whether each frame reaches the terminal as the bytes the renderer writes, rather than as the buffer's cells.
    private let rendersBytes: Bool
    private var output: [UInt8] = []
    private var pacing = FramePacing()
    /// How many frames have drawn, each an update that had something to do.
    public private(set) var frames = 0
    /// What the app copied to the clipboard, in order.
    public private(set) var copied: [String] = []
    /// The programs the app handed the terminal to, in order.
    public private(set) var programs: [[String]] = []
    /// What a program the app hands the terminal to does, standing in for it, such as an editor changing a file. It
    /// returns the program's exit status.
    public var runProgram: @MainActor ([String]) async -> Int32? = { _ in 0 }

    /// How long the host has run, on its test clock, which moves only when a test advances it.
    public var time: Duration { tree.time }

    /// A host for a terminal that's `colorScheme`, with its own `foreground` and `background` where it says them, cells
    /// `cellPixels` in size where it knows them, for an app that sizes its pictures, and whose test clock starts at
    /// `wallClock`, for views that follow the wall clock.
    ///
    /// The terminal takes each frame's cells, cursor, title, progress and notifications from the views, which is
    /// quicker than the bytes a terminal reads and shows the same, as Starling's own tests prove. With
    /// `rendersBytes`, each frame goes through the renderer as those bytes instead, as it always does for a terminal
    /// that draws pictures, for a test of what only the bytes carry: the modes, the alternate screen and `bytesRead`.
    public init<Content: View>(size: Size, colorScheme: ColorScheme = .dark, foreground: Color? = nil,
                               background: Color? = nil, reduceMotion: Bool = false,
                               capabilities: Capabilities = Capabilities(colorDepth: .truecolor),
                               cellPixels: Size? = nil, wallClock: Date = Date(timeIntervalSince1970: 0),
                               rendersBytes: Bool = false,
                               @ViewBuilder content: @escaping @MainActor () -> Content) {
        self.rendersBytes = rendersBytes || capabilities.kittyGraphics || capabilities.inlineImages
        environment = EnvironmentValues()
        environment.colorScheme = colorScheme
        environment.reduceMotion = reduceMotion
        environment.capabilities = capabilities
        environment.cellPixels = cellPixels
        environment.clock = AppClock(clock)
        environment.foreground = foreground
        environment.background = background
        tree = ViewTree(size: size, environment: environment, content: Root(content: content))
        tree.wallClockAtZero = wallClock.timeIntervalSince1970
        terminal = TestTerminal(size: size)
        terminal.read(Array("\u{1b}[?7l".utf8))
        renderer = Renderer(capabilities: capabilities)
        environment.quit = { [unowned self] in didQuit = true }
        environment.quitKeepingScreen = { [unowned self] in (didQuit, didKeepScreen) = (true, true) }
        environment.copy = { [unowned self] in copied.append($0) }
        environment.runInTerminal = { [weak self] arguments in
            guard let self else { return nil }
            programs.append(arguments)
            let status = await runProgram(arguments)
            // Taking the terminal back draws every view again.
            renderer.invalidate()
            tree.invalidateAll()
            update()
            return status
        }
        update()
    }

    /// Every row the terminal shows, without the blanks that end each.
    public var screen: String {
        update()
        return terminal.screen
    }

    /// Where `text` first shows, reading from the top, to click it or check its style.
    public func point(of text: String) -> Point? {
        update()
        return terminal.point(of: text)
    }

    /// Everywhere `text` shows, reading from the top.
    public func points(of text: String) -> [Point] {
        update()
        return terminal.points(of: text)
    }

    /// Brings the terminal up to date with whatever changed now, as the frame loop does after a terminal's event.
    public func update() {
        let hasChanges = tree.hasPendingChanges
        if tree.update() {
            frames += 1
            if hasChanges { pacing.drew(at: time) }
        }
        output.removeAll(keepingCapacity: true)
        if rendersBytes {
            renderer.render(tree.buffer, into: &output)
        } else {
            terminal.show(tree.buffer)
            renderer.renderTerminalState(of: tree.buffer, into: &output)
        }
        if !output.isEmpty { terminal.read(output) }
    }

    /// Moves the test clock on, drawing each frame along the way as the frame loop would: changes made before the
    /// clock moves as soon as pacing lets them, a frame interval after the last frame, and each moment the views
    /// wait on as it comes. A task sleeping on the environment's clock wakes at its moment, and runs once the test
    /// awaits, so a test of such a task waits with `wait(for:)` instead.
    public func advance(by duration: Duration) {
        let end = time + duration
        while true {
            let paced = tree.hasPendingChanges ? pacing.nextFrame(at: time) : tree.needsUpdate ? time : nil
            guard let next = [paced, tree.nextDeadline].compactMap(\.self).min(), next <= end else { break }
            tree.advance(to: max(time, next))
            update()
        }
        tree.advance(to: end)
        clock.advance(to: end)
        if tree.needsUpdate, !tree.hasPendingChanges || pacing.nextFrame(at: time) <= time { update() }
    }

    /// Lets the work the app's tasks have waiting run, such as what a task the clock woke does next, drawing what
    /// each round changes, until a round changes nothing, as the frame loop lets queued work run before a frame.
    public func settle() async {
        await clock.untilWokenRun()
        for _ in 0..<8 {
            await Task.yield()
            guard tree.hasPendingChanges else { break }
            update()
        }
    }

    /// Waits `duration` on the test clock as a person would, for an app whose tasks sleep on the environment's clock:
    /// each task starts before the clock moves, and each the clock wakes runs at its moment, before it moves on.
    public func wait(for duration: Duration) async {
        let end = time + duration
        await settle()
        while let next = clock.nextDeadline, next <= end {
            advance(by: next - time)
            await settle()
        }
        advance(by: end - time)
        await settle()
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

    /// A mouse button a test clicks or drags with.
    public enum MouseButton: Sendable {
        case left, right
    }

    public func click(at point: Point, button: MouseButton = .left) {
        let button: Mouse.Button = button == .left ? .left : .right
        _ = tree.handle(Mouse(.press(button), at: point))
        _ = tree.handle(Mouse(.release(button), at: point))
        update()
    }

    /// Moves the pointer to `point` with no button held, as a terminal reports every move.
    public func move(to point: Point) {
        _ = tree.handle(Mouse(.move, at: point))
        update()
    }

    /// Drags with `button` from `start` to `end`, then lets go there.
    public func drag(from start: Point, to end: Point, button: MouseButton = .left) {
        let button: Mouse.Button = button == .left ? .left : .right
        _ = tree.handle(Mouse(.press(button), at: start))
        _ = tree.handle(Mouse(.drag(button), at: end))
        _ = tree.handle(Mouse(.release(button), at: end))
        update()
    }

    /// Which way a notch of the wheel scrolls.
    public enum ScrollDirection: Sendable {
        case up, down, left, right
    }

    public func scroll(_ direction: ScrollDirection, at point: Point) {
        let direction: Mouse.Direction = switch direction {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        }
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
        tree.invalidateAll()
        update()
    }

    public func setFocused(_ isFocused: Bool) {
        tree.focus(isFocused)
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
