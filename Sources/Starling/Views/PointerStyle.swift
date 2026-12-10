/// The shape the mouse pointer takes over a view, as SwiftUI's pointer style is, where the terminal draws it: Ghostty,
/// kitty and iTerm2 from 3.7. A terminal that doesn't is never sent it, and neither is tmux, which would keep the
/// shape over its other panes.
public struct PointerStyle: Hashable, Sendable {
    /// The shape's name in CSS's terms, as Ghostty and kitty read it, and in X11's, as iTerm2 reads it.
    let css: String
    let x11: String

    /// A pointer for resizing a column, as a pane's edge shows it.
    public static let columnResize = PointerStyle(css: "ew-resize", x11: "sb_h_double_arrow")

    /// The OSC 22 that sets this shape in the names `names` reads, or with nil, no name, which puts back the
    /// terminal's own pointer: an arrow while the app takes the mouse, and a text cursor once it's given it back.
    static func sequence(_ style: PointerStyle?, in names: Names) -> String {
        let name = switch names {
        case .css: style?.css ?? ""
        case .x11: style?.x11 ?? ""
        }
        return "\u{1b}]22;\(name)\u{1b}\\"
    }

    /// The names a terminal reads a shape by.
    enum Names { case css, x11 }
}

extension View {
    /// Shows `style` while the mouse pointer is over the view, or the terminal's own pointer with nil.
    public func pointerStyle(_ style: PointerStyle?) -> some View {
        PointerStyler(style: style, content: self)
    }
}

struct PointerStyler<Content: View>: View, Modifier, Stateless {
    let style: PointerStyle?
    let content: Content
}

extension PointerStyler: @MainActor Equatable where Content: Equatable {}

@MainActor protocol PointerStyling { var style: PointerStyle? { get } }

extension PointerStyler: PointerStyling {}

extension ViewTree {
    /// The pointer style of the nearest view from `node` up that sets one, unless what it's in takes no clicks.
    func pointerStyle(from node: Node?) -> PointerStyle? {
        var current = node
        while let next = current {
            if next.inherited.isInert { return nil }
            if let styler = next.view as? any PointerStyling { return styler.style }
            current = next.parent
        }
        return nil
    }
}
