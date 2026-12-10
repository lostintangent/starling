import Observation

/// A choice among `Text` options marked with `.tag`, as SwiftUI's: `Picker("Model", selection: $model) {
/// ForEach(models) { Text($0.name).tag($0.id) } }`. It's a row whose title is its label, and its well shows the option
/// chosen, or `currentValueLabel` when none is, with `▾`. ← and → step through the options. Space opens a menu under
/// the well that keeps the keyboard: typing narrows the options and ranks them as `TextMatch` does, ↑ and ↓ move, ⏎
/// chooses and ⎋ closes. A tag stands for the selection's value whether or not the selection is optional.
public struct Picker<SelectionValue: Hashable, Content: View>: View, Primitive, FormRow, FormChoice, InputHandler {
    public var body: Never { fatalError() }

    let title: String
    let selection: Binding<SelectionValue>
    let content: Content
    let currentValueLabel: Text

    public init(_ title: String, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content,
                currentValueLabel: () -> Text = { Text("") }) {
        self.title = title
        self.selection = selection
        self.content = content()
        self.currentValueLabel = currentValueLabel()
    }

    func children(of node: Node, into children: inout [ChildView]) {
        let state = node.cache as? PickerState ?? PickerState()
        node.cache = state
        let well = HStack(spacing: 0) {
            (Text(" ") + (options.first(where: isChosen)?.label ?? currentValueLabel)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 1)
            Text("▾ ").foregroundStyle(node.inherited.secondary)
        }
        .background(.default)
        .popover(isPresented: state.isOpen, arrowEdge: .bottom) { menu(state, node: node) }
        children.append(ChildView(identity: [], view: LabeledContent(title) { well }))
    }

    /// The open menu, as wide as the well: a filter led by the tint's `›` over a rule, and the options it leaves, the
    /// one ⏎ chooses marked.
    private func menu(_ state: PickerState, node: Node) -> some View {
        let inherited = node.inherited, colors = inherited.menuColors, shown = state.shown(options)
        let label = (inherited.formLabelWidth ?? ColumnWidth.of(title) + 2) + 2
        var filter = TextEditor(text: Binding(get: { state.query }, set: { state.query = $0; state.highlighted = 0 }),
                                prompt: Text("Filter").foregroundStyle(inherited.secondary))
        filter.allowsNewlines = false
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(" \(Text("›").bold().foregroundStyle(inherited.tint)) ")
                filter.lineLimit(1).focused(state.menuFocus, equals: true)
            }
            Divider().foregroundStyle(colors.rule)
            ForEach(shown.indices, id: \.self) { index in
                let isOn = index == state.highlighted
                Text("\(Text(isOn ? "▌" : " ").foregroundStyle(inherited.tint)) \(Text(shown[index].option.label.string, highlighting: shown[index].match))")
                    .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                    .background(isOn ? colors.selection : colors.fill)
            }
        }
        .padding(1)
        .frame(width: max(24, node.frame.size.columns - label), alignment: .leading)
        .background(colors.fill)
        .overlay {
            Canvas { region in
                let style = region.style.foreground(colors.rule), last = region.size.columns - 1
                let rule = String(repeating: "─", count: max(0, last - 1))
                region.draw("╭\(rule)╮", at: .zero, style: style)
                for row in 1..<max(1, region.size.rows - 1) {
                    region.draw("│", at: Point(column: 0, row: row), style: style)
                    region.draw("│", at: Point(column: last, row: row), style: style)
                }
                region.draw("╰\(rule)╯", at: Point(column: 0, row: region.size.rows - 1), style: style)
            }
        }
    }

    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard let state = node.cache as? PickerState else { return .ignored }
        if state.isOpen {
            switch key {
            case Key(.down): state.highlighted = min(state.highlighted + 1, max(0, state.shown(options).count - 1))
            case Key(.up): state.highlighted = max(state.highlighted - 1, 0)
            case Key(.enter):
                let shown = state.shown(options)
                if shown.indices.contains(state.highlighted) { choose(shown[state.highlighted].option) }
                state.isOpen = false
            case Key(.escape): state.isOpen = false
            case Key(.tab), Key(.tab, .shift):
                // Moving on closes the menu, and the form moves.
                state.isOpen = false
                return .ignored
            default: return .ignored
            }
            return .handled
        }
        let step = key == Key(.left) ? -1 : key == Key(.right) ? 1 : 0
        guard step != 0 || key == Key(" ") else { return .ignored }
        let options = options, chosen = options.firstIndex(where: isChosen)
        if step == 0 {
            (state.query, state.highlighted, state.isOpen) = ("", chosen ?? 0, true)
        } else if !options.isEmpty {
            choose(options[((chosen ?? (step > 0 ? -1 : 0)) + step + options.count) % options.count])
        }
        return .handled
    }

    private func choose(_ option: PickerOption) {
        if let value = option.tag.base as? SelectionValue { selection.wrappedValue = value }
    }

    /// Whether an option stands for the selection: its tag cast to the selection's type, which wraps it in an
    /// optional where the selection is one, equals it.
    private func isChosen(_ option: PickerOption) -> Bool {
        option.tag.base as? SelectionValue == selection.wrappedValue
    }

    /// Each `Text` inside that a tag marks, in order.
    private var options: [PickerOption] {
        var views: [ChildView] = []
        collect(content, at: [], into: &views)
        return views.compactMap { child in
            var view = child.view, tag: AnyHashable?
            while true {
                if tag == nil, let tagged = view as? any TaggedView { tag = tagged.tag }
                if let text = view as? Text { return tag.map { PickerOption(tag: $0, label: text) } }
                guard let modifier = view as? any Modifier else { return nil }
                view = modifier.content
            }
        }
    }
}

extension View {
    /// The value this view stands for among a picker's options.
    public func tag<Value: Hashable>(_ tag: Value) -> some View {
        Tagged(tag: AnyHashable(tag), content: self)
    }
}

struct Tagged<Content: View>: View, Modifier, TaggedView, Stateless {
    let tag: AnyHashable
    let content: Content
}

extension Tagged: @MainActor Equatable where Content: Equatable {}

@MainActor protocol TaggedView { var tag: AnyHashable { get } }

struct PickerOption {
    let tag: AnyHashable
    let label: Text
}

/// What a picker keeps while it's shown: whether its menu is open, what's typed in its filter, which has the keyboard
/// while it's open, and the option ⏎ chooses.
@Observable
@MainActor
final class PickerState {
    var isOpen = false
    var query = ""
    var highlighted = 0
    let menuFocus = Focus(true)

    func shown(_ options: [PickerOption]) -> [(option: PickerOption, match: TextMatch)] {
        options.ranked(matching: query, by: \.label.string).map { ($0.element, $0.match) }
    }
}
