import Observation

/// What Starling knows about where the views run: the terminal's colors and light or dark, whether its window has
/// focus, whether motion is reduced, its size and what it can do. A view reads one with `@Environment`, and a change
/// invalidates only the views that read it.
@Observable
@MainActor
public final class EnvironmentValues {
    public package(set) var colorScheme: ColorScheme = .dark
    /// The terminal's own ink and fill, as OSC 10 and 11 report them.
    public package(set) var foreground: Color?
    public package(set) var background: Color?
    /// Whether the terminal's window has focus. Motion stops while it doesn't.
    public package(set) var isFocused = true
    public package(set) var reduceMotion = false
    public package(set) var size = Size.zero
    public package(set) var capabilities = Capabilities()
    /// A cell's size in pixels, the width and the height, for images made to fit cells, or nil where it isn't known.
    public package(set) var cellPixels: Size?
    /// The clock the views share, which a `.task(id:)` waits on, as for the keyboard's cursor to rest.
    public package(set) var clock = AppClock(start: .now)
    /// Ends the app and gives the terminal back: `quit()`.
    public package(set) var quit: @MainActor () -> Void = {}
    /// Ends the app as `quit` does, but leaves its screen showing its last frame, for a program that takes the
    /// terminal over at once, such as the app's next version, which it execs once `App.run` returns. A Starling app
    /// started next takes that screen over as it is, so the shell never shows between them.
    public package(set) var quitKeepingScreen: @MainActor () -> Void = {}
    /// Copies text to the clipboard of the person at the terminal, which `Clipboard.copy` calls.
    package var copy: @MainActor (String) -> Void = { _ in }
    /// Hands the terminal to a program, such as an editor, until it exits, then draws every view again, and returns
    /// its exit status, or nil when it couldn't start:
    /// `await runInTerminal(["sh", "-c", "exec $EDITOR \"$1\"", "sh", path])`.
    public package(set) var runInTerminal: @MainActor ([String]) async -> Int32? = { _ in nil }

    package init() {}

    /// The environment of the views being evaluated.
    static var current = EnvironmentValues()
    /// Whether a view's `body` is being evaluated, when `current` is its tree's.
    static var isEvaluating = false
}

/// A value from the environment of the tree a view is in, read while its `body` runs, or later, as a key's handler
/// calls an action such as `quit`.
@propertyWrapper
public struct Environment<Value> {
    let keyPath: KeyPath<EnvironmentValues, Value>
    /// The environment the view was made in, which a read outside a `body` uses, since by then another tree, as
    /// another test's, may be evaluating.
    let madeIn: EnvironmentValues

    @MainActor
    public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {
        self.keyPath = keyPath
        madeIn = EnvironmentValues.current
    }

    @MainActor
    public var wrappedValue: Value {
        (EnvironmentValues.isEvaluating ? EnvironmentValues.current : madeIn)[keyPath: keyPath]
    }
}

/// Two reads of one value of one environment are equal, so a view that holds only them is equal to itself.
extension Environment: Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.keyPath == rhs.keyPath && lhs.madeIn === rhs.madeIn }
}
