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
    /// Ends the app and gives the terminal back.
    public package(set) var quit = Action {}
    /// Hands the terminal to the shell until the app is continued, as ⌃Z does.
    public package(set) var suspend = Action {}
    /// Copies text to the clipboard of the person at the terminal, on their own Mac or over SSH.
    public package(set) var copy = CopyAction { _ in }

    package init() {}

    /// The environment of the views being evaluated.
    static var current = EnvironmentValues()

    /// Something the environment can do when called, such as quitting.
    public struct Action {
        let perform: @MainActor () -> Void

        package init(_ perform: @escaping @MainActor () -> Void) {
            self.perform = perform
        }

        @MainActor
        public func callAsFunction() { perform() }
    }
}

/// Copies text to the clipboard: `copy(message.text)`.
public struct CopyAction {
    let perform: @MainActor (String) -> Void

    package init(_ perform: @escaping @MainActor (String) -> Void) {
        self.perform = perform
    }

    @MainActor
    public func callAsFunction(_ text: String) { perform(text) }
}

/// A value from the environment, read while a view's `body` runs.
@propertyWrapper
public struct Environment<Value> {
    let keyPath: KeyPath<EnvironmentValues, Value>

    public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {
        self.keyPath = keyPath
    }

    @MainActor
    public var wrappedValue: Value { EnvironmentValues.current[keyPath: keyPath] }
}
