/// A label that runs `action` when it's clicked, as SwiftUI's button does, and lights while the pointer is over it.
/// A key reaches it through `.onKeyPress`, as it reaches any view. In a `.contextMenu`, it's an item, with its role
/// and its `.keyboardShortcut`.
public struct Button<Label: View>: View {
    let action: @MainActor () -> Void
    let label: Label
    let role: ButtonRole?
    /// The key that does it in a menu, which the menu shows beside it.
    var shortcut: Key?

    public init(role: ButtonRole? = nil, action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Label) {
        self.action = action
        self.label = label()
        self.role = role
    }

    public var body: some View { label.onTapGesture(perform: action) }

    /// The key that does it in a menu, such as `"p"`, or `.enter` for what ⏎ does from where the menu opened.
    public func keyboardShortcut(_ key: Key) -> Button {
        var button = self
        button.shortcut = key
        return button
    }

    public func keyboardShortcut(_ character: Character) -> Button { keyboardShortcut(Key(character)) }
}

extension Button where Label == Text {
    /// A button whose label is `title`.
    public init(_ title: some StringProtocol, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { Text(title) }
    }
}

/// What a button does, as SwiftUI's roles say: a destructive one deletes or removes, and a menu shows its title in
/// its destructive ink.
public struct ButtonRole: Hashable, Sendable {
    let name: String

    public static let destructive = ButtonRole(name: "destructive")
}
