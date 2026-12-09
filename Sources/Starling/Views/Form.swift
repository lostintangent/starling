/// Controls in rows, as a Mac's settings form lays them out: each row's label in a column as wide as the longest, plus
/// two, beside its control, and what follows a control in its row, such as a note on what's wrong with it, under the
/// control. Sections are a blank line apart, with their footers under the controls.
///
/// The labels' column fits the labels the form is given too, as those of rows it shows only sometimes, so the controls
/// stay where they are when those rows come and go. The row that has the keyboard shows the tint's `▌` at the form's
/// edge and its label in ink, and the others' labels are in the secondary ink. ⇥ and ⇧⇥ give the keyboard to the next and previous rows `.focused` makes focusable, ↑
/// and ↓ do too from a picker, and a click gives it to the row clicked.
public struct Form<Content: View>: View, Primitive, InputHandler {
    public var body: Never { fatalError() }

    let labels: [String]
    let content: Content

    public init(fitting labels: String..., @ViewBuilder content: () -> Content) {
        self.labels = labels
        self.content = content()
    }

    func children(of node: Node, into children: inout [ChildView]) {
        var items: [ChildView] = []
        collect(content, at: [], into: &items)
        var titles = labels
        var isAfterSection = false
        for item in items {
            guard let section = item.view as? any FormSection else {
                if isAfterSection { children.append(ChildView(identity: item.identity + [.first], view: Text(" "))) }
                isAfterSection = false
                titles += formTitle(of: item.view).map { [$0] } ?? []
                children.append(item)
                continue
            }
            if !children.isEmpty { children.append(ChildView(identity: item.identity + [.first], view: Text(" "))) }
            var rows: [ChildView] = []
            collect(section.rows, at: item.identity + [.second], into: &rows)
            titles += rows.compactMap { formTitle(of: $0.view) }
            children += rows
            // A footer that shows nothing, as an `if` that's false, takes no line.
            var footer: [ChildView] = []
            if let content = section.footer { collect(content, at: [], into: &footer) }
            if !footer.isEmpty {
                children.append(ChildView(identity: item.identity + [.index(0)], view: FormFooter(content: footer)))
            }
            isAfterSection = true
        }
        node.cache = FormLayout(labelWidth: (titles.map { ColumnWidth.of($0) }.max() ?? 0) + 2)
    }

    func inherit(_ inherited: inout Inherited, from node: Node) {
        inherited.formLabelWidth = (node.cache as? FormLayout)?.labelWidth
    }

    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result {
        let rows = node.children.compactMap(Self.focusable)
        let current = rows.firstIndex { $0.target.isFocused }
        let isOnChoice = current.map { rows[$0].isChoice } ?? false
        let step: Int
        switch key {
        case Key(.tab): step = 1
        case Key(.tab, .shift): step = -1
        case Key(.down) where isOnChoice: step = 1
        case Key(.up) where isOnChoice: step = -1
        default: return .ignored
        }
        guard !rows.isEmpty else { return .ignored }
        rows[((current ?? (step > 0 ? -1 : 0)) + step + rows.count) % rows.count].target.takeFocus()
        return .handled
    }

    func handle(_ mouse: Mouse, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard mouse.action == .press(.left),
              let row = node.children.first(where: { $0.frame.contains(mouse.position) }),
              let focusable = Self.focusable(row) else { return .ignored }
        focusable.target.takeFocus()
        return .handled
    }

    /// The view in a row that `.focused` makes focusable, and whether the row is a picker's, which ↑ and ↓ leave.
    private static func focusable(_ row: Node) -> (target: any FocusTarget, isChoice: Bool)? {
        var nodes = [row]
        while let node = nodes.popLast() {
            if let target = node.view as? any FocusTarget {
                return (target, contains(node) { $0.primitive is any FormChoice })
            }
            nodes += node.children.reversed()
        }
        return nil
    }

    private static func contains(_ node: Node, where matches: (Node) -> Bool) -> Bool {
        matches(node) || node.children.contains { contains($0, where: matches) }
    }
}

/// The width of a form's labels' column.
final class FormLayout {
    let labelWidth: Int
    init(labelWidth: Int) { self.labelWidth = labelWidth }
}

/// A view a form takes a row's label from.
@MainActor
protocol FormRow {
    var title: String { get }
}

/// A picker's row, which ↑ and ↓ leave.
@MainActor
protocol FormChoice {}

/// The label of the row a view is, through the modifiers around it.
@MainActor
func formTitle(of view: any View) -> String? {
    var view = view
    while true {
        if let row = view as? any FormRow { return row.title }
        guard let modifier = view as? any Modifier else { return nil }
        view = modifier.content
    }
}

/// Rows of a form that go together, a blank line from the rows around them, with a footer under their controls.
public struct Section<Content: View, Footer: View>: View, Primitive, FormSection {
    public var body: Never { fatalError() }

    let content: Content
    let footerContent: Footer?

    public init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.content = content()
        footerContent = footer()
    }

    var rows: any View { content }
    var footer: (any View)? { footerContent }

    func children(into children: inout [ChildView]) {
        collect(content, at: [.first], into: &children)
        if let footerContent { children.append(ChildView(identity: [.second], view: footerContent)) }
    }
}

extension Section where Footer == EmptyView {
    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
        footerContent = nil
    }
}

/// What a form takes apart: a section's rows and its footer.
@MainActor
protocol FormSection {
    var rows: any View { get }
    var footer: (any View)? { get }
}

/// A section's footer, under the controls.
struct FormFooter: View, Primitive {
    var body: Never { fatalError() }

    let content: [ChildView]

    func children(of node: Node, into children: inout [ChildView]) {
        let indent = String(repeating: " ", count: (node.inherited.formLabelWidth ?? 0) + 1)
        children.append(ChildView(identity: [], view: HStack(alignment: .top, spacing: 0) {
            Text(indent)
            ChildViews(content)
            Text(" ")
        }))
    }
}

/// A row with a label: in a form, its label in the labels' column, and its content beside it, one view under another.
/// Elsewhere, its label and then its content.
public struct LabeledContent<Content: View>: View, Primitive, FormRow {
    public var body: Never { fatalError() }

    let title: String
    let content: Content

    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    func children(of node: Node, into children: inout [ChildView]) {
        let inherited = node.inherited
        guard let width = inherited.formLabelWidth else {
            children.append(ChildView(identity: [], view: HStack(alignment: .top, spacing: 1) {
                Text(title)
                VStack(alignment: .leading, spacing: 0) { content }
            }))
            return
        }
        let isOn = inherited.hasFocus
        children.append(ChildView(identity: [], view: HStack(alignment: .top, spacing: 0) {
            Text(isOn ? "▌" : " ").foregroundStyle(inherited.tint)
            Text(title).foregroundStyle(isOn ? inherited.style.foreground : inherited.secondary).lineLimit(1)
                .frame(width: width, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) { content }
            Text(" ")
        }))
    }

    // The controls inside draw as themselves, not as rows of their own.
    func inherit(_ inherited: inout Inherited) { inherited.formLabelWidth = nil }
}

/// A field for a line of text, or with a vertical axis, for lines that wrap and grow within `.lineLimit`'s range. It
/// edits as a `TextEditor` does, in a well of the terminal's own background. In a form, its title is its row's label.
public struct TextField: View, Primitive, FormRow {
    public var body: Never { fatalError() }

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

    func children(of node: Node, into children: inout [ChildView]) {
        var editor = TextEditor(text: text, prompt: prompt)
        editor.allowsNewlines = axis == .vertical
        let well = HStack(spacing: 0) {
            Text(" ")
            if axis == .vertical { editor } else { editor.lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.default)
        if node.inherited.formLabelWidth != nil {
            children.append(ChildView(identity: [], view: LabeledContent(title) { well }))
        } else {
            children.append(ChildView(identity: [], view: well))
        }
    }
}

/// Views already gathered, such as a section's footer, one under another.
struct ChildViews: View, Primitive {
    var body: Never { fatalError() }

    let views: [ChildView]

    init(_ views: [ChildView]) { self.views = views }

    func children(into children: inout [ChildView]) { children += views }
}
