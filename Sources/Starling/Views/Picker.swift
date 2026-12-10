import Observation

/// A choice among `Text` options marked with `.tag`, as SwiftUI's: `Picker("Model", selection: $model) {
/// ForEach(models) { Text($0.name).tag($0.id) } }`. It's a row whose title is its label, and its well shows the option
/// chosen, or `currentValueLabel` when none is, with `▾`. ← and → step through the options. Space or a click opens a
/// menu under the well that keeps the keyboard: typing narrows the options and ranks them as `TextMatch` does, ↑ and ↓
/// or the pointer move, ⏎ or a click chooses, and ⎋ or a click away closes. A tag stands for the selection's value whether or not the selection is optional.
public struct Picker<SelectionValue: Hashable, Content: View>: View, Primitive, FormRow, FormChoice, InputHandler {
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

    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        let state = node.cache as? PickerState ?? PickerState()
        node.cache = state
        let options = options, chosen = options.firstIndex(where: isChosen)
        let well = HStack(spacing: 0) {
            (Text(" ") + (chosen.map { options[$0].label } ?? currentValueLabel)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 1)
            Text("▾ ").foregroundStyle(node.inherited.secondary)
        }
        .background(.default)
        // A click on the well opens the menu or closes it, and one outside it closes it.
        .onTapGesture {
            if state.isOpen { state.isOpen = false } else { open(state, at: chosen) }
        }
        .popover(isPresented: Binding(get: { state.isOpen }, set: { state.isOpen = $0 }), arrowEdge: .bottom) {
            menu(state, options: options, node: node, in: tree)
        }
        children.append(ChildView(identity: [], view: LabeledContent(title) { well }))
    }

    /// The open menu, as wide as the well: a filter led by the tint's `›` over a rule, and the options it leaves, the
    /// one ⏎ chooses marked. It builds only as many options as the screen has room for, around the marked one.
    private func menu(_ state: PickerState, options: [PickerOption], node: Node, in tree: ViewTree) -> some View {
        let inherited = node.inherited, colors = inherited.menuColors
        let shown = state.show(options)
        let label = (inherited.formLabelWidth ?? ColumnWidth.of(title) + 2) + 2
        // Below or above the well, less the menu's edges, filter and rule.
        let room = max(tree.environment.size.rows - node.frame.maxRow, node.frame.minRow) - 4
        let window = state.window(of: shown.count, fitting: max(1, room))
        var filter = TextEditor(text: Binding(get: { state.query }, set: { state.query = $0; state.highlighted = 0 }),
                                prompt: Text("Filter").foregroundStyle(inherited.secondary))
        filter.allowsNewlines = false
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(" \(Text("›").bold().foregroundStyle(inherited.tint)) ")
                filter.lineLimit(1).focused(state.menuFocus, equals: true)
            }
            Divider().foregroundStyle(colors.rule)
            ForEach(window, id: \.self) { index in
                let isOn = index == state.highlighted
                Text("\(Text(isOn ? "▌" : " ").foregroundStyle(inherited.tint)) \(Text(shown[index].option.label.string, highlighting: shown[index].match))")
                    .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                    .background(isOn ? colors.selection : colors.fill)
                    // The pointer moves the one mark the arrows do, and a click chooses.
                    .onTapGesture {
                        choose(shown[index].option)
                        state.isOpen = false
                    }
                    .onHover { if $0 { state.highlighted = index } }
                    .hoverEffectDisabled()
            }
        }
        .padding(1)
        .frame(width: max(24, node.frame.size.columns - label), alignment: .leading)
        // The edge is drawn under the options, so the pointer reaches them through it.
        .background {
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
        .background(colors.fill)
    }

    func handle(_ key: Key, node: Node, tree: ViewTree) -> KeyPress.Result {
        guard let state = node.cache as? PickerState else { return .ignored }
        if state.isOpen {
            let shown = state.shown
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
        let step = key == Key(.left) ? -1 : key == Key(.right) ? 1 : 0
        guard step != 0 || key == Key(" ") else { return .ignored }
        let options = options, chosen = options.firstIndex(where: isChosen)
        if step == 0 {
            open(state, at: chosen)
        } else if !options.isEmpty {
            choose(options[((chosen ?? (step > 0 ? -1 : 0)) + step + options.count) % options.count])
        }
        return .handled
    }

    /// Opens the menu with an empty filter, marking the option chosen, or the first.
    private func open(_ state: PickerState, at chosen: Int?) {
        (state.query, state.highlighted, state.isOpen) = ("", chosen ?? 0, true)
    }

    // A click on a picker gives the keyboard to its row, as on any control.
    func mount(_ node: Node, in tree: ViewTree) { tree.controls.insert(node.id) }
    func unmount(_ node: Node, from tree: ViewTree) { tree.controls.remove(node.id) }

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
            guard let tag = Starling.tag(of: child.view), let label = text(in: child.view) else { return nil }
            return PickerOption(tag: tag, label: label)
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

/// The tag a view stands for, through the modifiers around it.
@MainActor
func tag(of view: any View) -> AnyHashable? {
    var view = view
    while true {
        if let tagged = view as? any TaggedView { return tagged.tag }
        guard let modifier = view as? any Modifier else { return nil }
        view = modifier.content
    }
}

/// The text a view is, through the modifiers around it.
@MainActor
private func text(in view: any View) -> Text? {
    var view = view
    while true {
        if let text = view as? Text { return text }
        guard let modifier = view as? any Modifier else { return nil }
        view = modifier.content
    }
}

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
    /// The options the open menu shows, ranked for the filter, as it last drew them, which the keys move through.
    @ObservationIgnored private(set) var shown: [(option: PickerOption, match: TextMatch)] = []
    /// The first of them the menu shows, which moves only as far as keeps the marked one in view.
    @ObservationIgnored private var first = 0

    /// Ranks `options` for the filter, as the menu shows them.
    func show(_ options: [PickerOption]) -> [(option: PickerOption, match: TextMatch)] {
        shown = options.ranked(matching: query, by: \.label.string).map { ($0.element, $0.match) }
        return shown
    }

    /// The indices of `count` options to build for a menu with room for `rows`, around the marked one.
    func window(of count: Int, fitting rows: Int) -> Range<Int> {
        if highlighted < first { first = highlighted }
        if highlighted >= first + rows { first = highlighted - rows + 1 }
        first = max(0, min(first, count - rows))
        return first..<min(count, first + rows)
    }
}
