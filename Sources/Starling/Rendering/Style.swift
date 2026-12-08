/// How a cell draws: its ink, its fill, its attributes and the link it opens.
public struct Style: Hashable, Sendable {
    public var foreground: Color
    public var background: Color
    public var attributes: Attributes
    /// A URL the terminal opens when the cell is clicked, written with OSC 8.
    public var link: String?

    public init(foreground: Color = .default, background: Color = .default, attributes: Attributes = [],
                link: String? = nil) {
        self.foreground = foreground
        self.background = background
        self.attributes = attributes
        self.link = link
    }

    /// The terminal's own ink and fill, with no attributes.
    public static let plain = Style()

    public struct Attributes: OptionSet, Hashable, Sendable {
        public let rawValue: UInt8

        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let bold = Attributes(rawValue: 1 << 0)
        public static let dim = Attributes(rawValue: 1 << 1)
        public static let italic = Attributes(rawValue: 1 << 2)
        public static let underline = Attributes(rawValue: 1 << 3)
        public static let inverse = Attributes(rawValue: 1 << 4)
        public static let strikethrough = Attributes(rawValue: 1 << 5)
        /// A cell of a kitty graphics placeholder, whose ink is an image's id and is written exactly.
        static let placeholder = Attributes(rawValue: 1 << 7)
    }

    /// Whether a blank cell in this style looks the same as one the terminal erases with it as the current style.
    /// Erasing fills with the background alone, and inverse, underline and strikethrough show on a blank.
    var erases: Bool {
        attributes.isDisjoint(with: [.inverse, .underline, .strikethrough]) && link == nil
    }
}

extension Style {
    public func foreground(_ color: Color) -> Style {
        var style = self
        style.foreground = color
        return style
    }

    public func background(_ color: Color) -> Style {
        var style = self
        style.background = color
        return style
    }

    public func adding(_ attributes: Attributes) -> Style {
        var style = self
        style.attributes.formUnion(attributes)
        return style
    }
}
