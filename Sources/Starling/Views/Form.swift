/// Controls in rows, as a Mac's settings form lays them out: each label in a column as wide as the longest, plus two,
/// beside its control, counting the labels it's given for rows it shows only sometimes, so the controls hold still
/// when those come. The row that has the keyboard shows the tint's `▌` and its label in ink, and the others' labels
/// are in the secondary ink. ⇥ and ⇧⇥ move the keyboard through the rows `.focused` marks, ↑ and ↓ do too from a
/// picker, and a click gives it to the row clicked.
public struct Form<Content: View>: View, Primitive, InputHandler, Stateless {
    let labels: [String]
    let content: Content

    public init(fitting labels: String..., @ViewBuilder content: () -> Content) {
        self.labels = labels
        self.content = content()
    }

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        collect(content, at: [], into: &children)
        let titles = labels + children.compactMap { formTitle(of: $0.view) }
        // The node keeps the width of the labels' column.
        node.cache = (titles.map { ColumnWidth.of($0) }.max() ?? 0) + 2
    }

    func inherit(_ inherited: inout Inherited, from node: Node) { inherited.formLabelWidth = node.cache as? Int }

    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result {
        let rows = node.children.compactMap(Self.focusable)
        let current = rows.firstIndex { $0.target.isFocused }
        let isOnChoice = current.map { rows[$0].isChoice } ?? false
        let step = switch key {
        case Key(.tab): 1
        case Key(.tab, .shift): -1
        case Key(.down) where isOnChoice: 1
        case Key(.up) where isOnChoice: -1
        default: 0
        }
        guard step != 0, !rows.isEmpty else { return .ignored }
        rows[((current ?? (step > 0 ? -1 : 0)) + step + rows.count) % rows.count].target.takeFocus()
        return .handled
    }

    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard mouse.action == .press(.left), let row = node.children.first(where: { $0.frame.contains(mouse.position) }),
              let focusable = Self.focusable(row) else { return .ignored }
        focusable.target.takeFocus()
        return .handled
    }

    /// The view in a row that `.focused` makes focusable, and whether it holds a picker, which ↑ and ↓ leave.
    private static func focusable(_ row: Node) -> (target: any FocusTarget, isChoice: Bool)? {
        func contains(_ node: Node, _ matches: (Node) -> Bool) -> Bool {
            matches(node) || node.children.contains { contains($0, matches) }
        }
        var nodes = [row]
        while let node = nodes.popLast() {
            if let target = node.view as? any FocusTarget { return (target, contains(node) { $0.primitive is any FormChoice }) }
            nodes += node.children.reversed()
        }
        return nil
    }
}

/// A view whose title a form's labels' column fits, and a picker, which ↑ and ↓ leave.
@MainActor protocol FormRow { var title: String { get } }
@MainActor protocol FormChoice {}

/// The title of the row a view is, through the modifiers around it.
@MainActor
func formTitle(of view: any View) -> String? {
    var view = view
    while true {
        if let row = view as? any FormRow { return row.title }
        guard let modifier = view as? any Modifier else { return nil }
        view = modifier.content
    }
}

/// A row with a label: the label in the form's labels' column, or as wide as it needs outside a form, and beside it
/// its content, one view under another, so a note on a field sits under the field.
public struct LabeledContent<Content: View>: View, Primitive, FormRow {
    // It reads only what it inherits, and its content is gathered by the stack it builds around it.
    var readsNothing: Bool { true }

    let title: String
    let content: Content

    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        let inherited = node.inherited
        // A row without a label is a note under the controls, which never has the keyboard.
        let isOn = inherited.hasFocus && !title.isEmpty
        children.append(ChildView(identity: [], view: HStack(alignment: .top, spacing: 0) {
            Text(isOn ? "▌" : " ").foregroundStyle(inherited.tint)
            Text(title).foregroundStyle(isOn ? inherited.style.foreground : inherited.secondary).lineLimit(1)
                .frame(width: inherited.formLabelWidth ?? ColumnWidth.of(title) + 2, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) { content }
            Text(" ")
        }))
    }

    // The controls inside draw as themselves, not as rows of their own.
    func inherit(_ inherited: inout Inherited) { inherited.formLabelWidth = nil }
}

/// A field for a line of text, or with a vertical axis, for lines that wrap and grow within `.lineLimit`'s range. It
/// edits as a `TextEditor` does, in a well of the terminal's own background. As in SwiftUI, a field that's a form's
/// row is labeled with its title, and anywhere else its title is its prompt when it has none.
public struct TextField: View, Primitive, FormRow {
    // It reads only what it inherits, and its editor reads the text.
    var readsNothing: Bool { true }

    let title: String
    let text: Binding<String>
    let prompt: Text?
    let axis: Axis

    public init(_ title: String, text: Binding<String>, prompt: Text? = nil, axis: Axis = .horizontal) {
        self.title = title
        self.text = text
        self.prompt = prompt
        self.axis = axis
    }

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        let isRow = node.inherited.formLabelWidth != nil
        var editor = TextEditor(text: text, prompt: isRow ? prompt : prompt ?? Text(title))
        editor.allowsNewlines = axis == .vertical
        let field = HStack(spacing: 0) {
            Text(" ")
            if axis == .vertical { editor } else { editor.lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.default)
        if isRow {
            children.append(ChildView(identity: [.first], view: LabeledContent(title) { field }))
        } else {
            children.append(ChildView(identity: [.second], view: field))
        }
    }
}
