import Observation

/// A choice among options, each a `Text` marked with `.tag`, as SwiftUI's:
/// `Picker("Model", selection: $model) { ForEach(models) { Text($0.name).tag($0.id) } }`.
///
/// Its well shows the option chosen, or `currentValueLabel` when none is, with `▾` at its end. ← and → step through
/// the options. Space opens a menu under the well, which keeps the keyboard until it closes: typing narrows its options
/// and ranks them as `TextMatch` does, with the matched letters in bold, ↑ and ↓ move, ⏎ chooses and ⎋ closes. In a
/// form, its title is its row's label. A tag stands for the selection's value whether or not it's optional, so
/// `.tag("a")` and `.tag(Optional("a"))` both stand for a `String?` selection's `"a"`.
public struct Picker<SelectionValue: Hashable, Content: View, CurrentValueLabel: View>: View, Primitive, FormRow,
    FormChoice, InputHandler {
    public var body: Never { fatalError() }

    let title: String
    let selection: Binding<SelectionValue>
    let content: Content
    let currentValueLabel: CurrentValueLabel?

    public init(_ title: String, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content,
                @ViewBuilder currentValueLabel: () -> CurrentValueLabel) {
        self.title = title
        self.selection = selection
        self.content = content()
        self.currentValueLabel = currentValueLabel()
    }

    func children(of node: Node, into children: inout [ChildView]) {
        let state = node.cache as? PickerState ?? PickerState()
        node.cache = state
        let inherited = node.inherited
        let chosen = options.first(where: isChosen)
        let well = HStack(spacing: 0) {
            if let chosen {
                (Text(" ") + chosen.label).lineLimit(1).truncationMode(.tail)
            } else {
                HStack(spacing: 0) { Text(" "); currentValueLabel }.lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 1)
            Text("▾ ").foregroundStyle(inherited.secondary)
        }
        .background(.default)
        .popover(isPresented: state.isOpen, arrowEdge: .bottom) { menu(state, node: node) }
        if inherited.formLabelWidth != nil {
            children.append(ChildView(identity: [], view: LabeledContent(title) { well }))
        } else {
            children.append(ChildView(identity: [], view: well))
        }
    }

    /// The open menu, as wide as the well: a filter led by the tint's `›` over a rule, and the options it leaves, the
    /// one ⏎ chooses marked.
    private func menu(_ state: PickerState, node: Node) -> some View {
        let inherited = node.inherited
        let colors = inherited.menuColors
        let shown = state.shown(options)
        let width = max(24, node.frame.size.columns - (inherited.formLabelWidth.map { $0 + 2 } ?? 0))
        var filter = TextEditor(text: Binding(get: { state.query }, set: { state.query = $0; state.highlighted = 0 }),
                                prompt: Text("Filter").foregroundStyle(inherited.secondary))
        filter.allowsNewlines = false
        return MenuPanel(width: width, colors: colors) {
            HStack(spacing: 0) {
                Text(" \(Text("›").bold().foregroundStyle(inherited.tint)) ")
                filter.lineLimit(1).focused(state.menuFocus, equals: true)
            }
            Divider().foregroundStyle(colors.rule)
            ForEach(shown.indices, id: \.self) { index in
                let isHighlighted = index == state.highlighted
                Text("\(Text(isHighlighted ? "▌" : " ").foregroundStyle(inherited.tint)) \(Text(shown[index].option.label.string, highlighting: shown[index].match))")
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isHighlighted ? colors.selection : colors.fill)
            }
        }
    }

    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard let state = node.cache as? PickerState else { return .ignored }
        let options = options
        if state.isOpen {
            let shown = state.shown(options)
            switch key {
            case Key(.down): state.highlighted = min(state.highlighted + 1, max(0, shown.count - 1))
            case Key(.up): state.highlighted = max(state.highlighted - 1, 0)
            case Key(.enter):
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
        let chosen = options.firstIndex(where: isChosen)
        switch key {
        case Key(.left), Key(.right):
            guard !options.isEmpty else { break }
            let step = key == Key(.left) ? -1 : 1
            choose(options[((chosen ?? (step > 0 ? -1 : 0)) + step + options.count) % options.count])
        case Key(" "):
            state.query = ""
            state.highlighted = chosen ?? 0
            state.isOpen = true
        default:
            return .ignored
        }
        return .handled
    }

    private func choose(_ option: PickerOption) {
        if let value = option.tag.base as? SelectionValue { selection.wrappedValue = value }
    }

    /// Whether an option stands for the selection, as its tag cast to the selection's type, which wraps a value in an
    /// optional where the selection is one.
    private func isChosen(_ option: PickerOption) -> Bool {
        option.tag.base as? SelectionValue == selection.wrappedValue
    }

    /// The options, in order: each `Text` inside that a tag marks.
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

extension Picker where CurrentValueLabel == EmptyView {
    public init(_ title: String, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.title = title
        self.selection = selection
        self.content = content()
        currentValueLabel = nil
    }
}

extension View {
    /// The value this view stands for among a picker's options.
    public func tag<Value: Hashable>(_ tag: Value) -> some View {
        Tagged(tag: AnyHashable(tag), content: self)
    }
}

struct Tagged<Content: View>: View, Modifier, TaggedView {
    let tag: AnyHashable
    let content: Content
}

@MainActor
protocol TaggedView {
    var tag: AnyHashable { get }
}

struct PickerOption {
    let tag: AnyHashable
    let label: Text
}

/// What a picker keeps while it's shown: whether its menu is open, what's typed in the menu's filter, and the option
/// ⏎ chooses.
@Observable
@MainActor
final class PickerState {
    var isOpen = false
    var query = ""
    var highlighted = 0
    /// The keyboard's place in the menu's filter, which it has while the menu is open.
    let menuFocus = Focus(true)

    func shown(_ options: [PickerOption]) -> [(option: PickerOption, match: TextMatch)] {
        options.ranked(matching: query, by: \.label.string).map { ($0.element, $0.match) }
    }
}

/// A menu's panel: its options on its fill, inside a rounded edge.
struct MenuPanel<Content: View>: View {
    let width: Int
    let colors: MenuColors
    let content: Content

    init(width: Int, colors: MenuColors, @ViewBuilder content: () -> Content) {
        self.width = width
        self.colors = colors
        self.content = content()
    }

    var body: some View {
        let rule = colors.rule
        VStack(alignment: .leading, spacing: 0) {
            Text("╭\(String(repeating: "─", count: max(0, width - 2)))╮").foregroundStyle(rule)
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 1)
                .frame(width: width, alignment: .leading)
                .background(alignment: .leading) {
                    Canvas { region in
                        let style = region.style.foreground(rule)
                        for row in 0..<region.size.rows {
                            region.draw("│", at: Point(column: 0, row: row), style: style)
                            region.draw("│", at: Point(column: region.size.columns - 1, row: row), style: style)
                        }
                    }
                }
            Text("╰\(String(repeating: "─", count: max(0, width - 2)))╯").foregroundStyle(rule)
        }
        .frame(width: width)
        .background(colors.fill)
    }
}
