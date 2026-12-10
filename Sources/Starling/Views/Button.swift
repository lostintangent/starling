/// A label that runs `action` when it's clicked, as SwiftUI's button does, and lights while the pointer is over it.
/// A key reaches it through `.onKeyPress`, as it reaches any view.
public struct Button<Label: View>: View {
    let action: @MainActor () -> Void
    let label: Label

    public init(action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Label) {
        self.action = action
        self.label = label()
    }

    public var body: some View { label.onTapGesture(perform: action) }
}

extension Button where Label == Text {
    /// A button whose label is `title`.
    public init(_ title: some StringProtocol, action: @escaping @MainActor () -> Void) {
        self.init(action: action) { Text(title) }
    }
}
