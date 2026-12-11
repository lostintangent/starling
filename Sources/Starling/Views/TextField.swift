/// Text to type, as SwiftUI's text field is: a line of it, or with a vertical axis, lines that wrap and grow a line
/// at a time within `.lineLimit`'s range, then scroll, as a composer's do. Enter runs the nearest `.onSubmit` around
/// it, or goes on to the app, as do ↑ and ↓ at its first and last lines. With a vertical axis, Shift+Enter and
/// Alt+Enter add a line. It edits as a `TextEditor` does, and an app that reads or places the cursor and what's
/// selected binds `selection`.
///
/// As in SwiftUI, a field that's a form's row is labeled with its title, and anywhere else its title is its prompt
/// when it has none. It sits in a well of the terminal's own background, unless `.textFieldStyle(.plain)` makes it
/// part of what's around it.
public struct TextField: View, Primitive, FormRow {
    // It reads only what it inherits, and its editor reads the text.
    var readsNothing: Bool { true }

    let title: String
    let text: Binding<String>
    let selection: Binding<TextSelection?>?
    let prompt: Text?
    let axis: Axis

    public init(_ title: String, text: Binding<String>, selection: Binding<TextSelection?>? = nil, prompt: Text? = nil,
                axis: Axis = .horizontal) {
        self.title = title
        self.text = text
        self.selection = selection
        self.prompt = prompt
        self.axis = axis
    }

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        let isRow = node.inherited.formLabelWidth != nil, isPlain = node.inherited.textFieldStyle == .plain
        let editor = EditableText(text: text, selection: selection, prompt: isRow ? prompt : prompt ?? Text(title),
                                  role: .field(newlines: axis == .vertical))
        // A vertical field takes the `.lineLimit` around it, and a horizontal one keeps to a line.
        @ViewBuilder var lines: some View {
            if axis == .vertical { editor } else { editor.lineLimit(1) }
        }
        func add(_ field: some View) {
            if isRow {
                children.append(ChildView(identity: [.first], view: LabeledContent(title) { field }))
            } else {
                children.append(ChildView(identity: [.second], view: field))
            }
        }
        if isPlain {
            add(lines)
        } else {
            add(HStack(spacing: 0) {
                Text(" ")
                lines
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.default))
        }
    }
}

/// How a text field looks: in a well of the terminal's own background, as it does unless it's told, or plain, as part
/// of what's around it.
public struct TextFieldStyle: Hashable, Sendable {
    private let isPlain: Bool

    public static let automatic = TextFieldStyle(isPlain: false)
    public static let plain = TextFieldStyle(isPlain: true)
}

extension View {
    /// How the text fields inside look.
    public func textFieldStyle(_ style: TextFieldStyle) -> some View {
        Inherit(.controls(textFieldStyle: style), content: self)
    }

    /// Runs `action` when Enter submits a text field inside, as a search field's does. The nearest one around a field
    /// takes it, and without one, Enter goes on to the app.
    public func onSubmit(_ action: @escaping @MainActor () -> Void) -> some View {
        SubmitHandler(action: action, content: self)
    }
}

/// What `.onSubmit` holds, which a field's Enter looks for around it.
@MainActor protocol Submitting {
    var action: @MainActor () -> Void { get }
}

struct SubmitHandler<Content: View>: View, Modifier, Stateless, Submitting {
    let action: @MainActor () -> Void
    let content: Content
}
