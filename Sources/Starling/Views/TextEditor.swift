/// A document to edit, as SwiftUI's text editor is: it fills the room it's offered and wraps the text to its width.
/// Enter adds a line, in place of what's selected, unless an `.onKeyPress(.enter)` around it takes Enter first, and ↑
/// and ↓ at the first and last lines go to the start and end. The wheel scrolls it, leaving the cursor where it is
/// until the next edit or move. It edits as a `TextField` does, and a click puts the cursor where it lands, or at the
/// end below the text. An app that reads or places the cursor and what's selected binds `selection`.
public struct TextEditor: View {
    let text: Binding<String>
    let selection: Binding<TextSelection?>?
    var lineStyle: (@MainActor (Substring, Int) -> Text)?

    public init(text: Binding<String>, selection: Binding<TextSelection?>? = nil) {
        self.text = text
        self.selection = selection
    }

    public var body: some View {
        var editor = EditableText(text: text, selection: selection, prompt: nil, role: .document)
        editor.lineStyle = lineStyle
        return editor
    }

    /// Styles the text as it shows, as syntax highlighting does: `style` gets each line between breaks that has a row
    /// on screen, before it wraps, and its number from 0, and gives back a `Text` of the same characters, styled with
    /// Text's own modifiers, which the line then draws in. A `Text` that doesn't spell its line leaves the line plain,
    /// so styling never changes what's typed. Only the lines on screen are styled, again when the text changes or
    /// the editor gets a new value, so a long document costs a screenful. What's selected shows above the styles.
    public func lineStyle(_ style: @escaping @MainActor (_ line: Substring, _ number: Int) -> Text) -> TextEditor {
        var editor = self
        editor.lineStyle = style
        return editor
    }
}

/// What's selected in a text field or editor, or where its cursor is when nothing is, as SwiftUI's `TextSelection`
/// says. It counts the characters before each end, where SwiftUI's holds `String.Index`es, since an index is good only
/// in the string it came from, and a binding's text is a new string after every edit.
public struct TextSelection: Hashable, Sendable {
    public var range: Range<Int>

    /// The cursor, after `insertionPoint` characters, with nothing selected.
    public init(insertionPoint: Int) {
        range = insertionPoint..<insertionPoint
    }

    public init(range: Range<Int>) {
        self.range = range
    }

    /// Whether it's only the cursor, with nothing selected.
    public var isInsertion: Bool { range.isEmpty }
}
