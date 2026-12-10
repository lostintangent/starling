/// One cell of a buffer: its glyph and its style, each a number the buffer interns, so a frame compares and copies
/// cells as integers.
package struct Cell: Equatable {
    package var glyph: Glyph
    package var style: UInt32

    static let blank = Cell(glyph: .space, style: 0)
    /// A cell no buffer holds, for one whose contents a terminal hasn't been told.
    package static let unknown = Cell(glyph: .unknown, style: 0)
}

/// What a cell shows: a scalar, a character of several scalars that its buffer interns, or the right half of a
/// wide character.
package struct Glyph: Equatable {
    var rawValue: UInt32

    static let space = Glyph(rawValue: 0x20)
    /// The right half of the wide character in the cell before it.
    package static let continuation = Glyph(rawValue: 1 << 29)
    /// A glyph no buffer draws, for cells whose contents the terminal hasn't been told.
    static let unknown = Glyph(rawValue: .max)

    private static let wide: UInt32 = 1 << 30
    private static let interned: UInt32 = 1 << 31

    init(rawValue: UInt32) { self.rawValue = rawValue }

    init(scalar: UInt32, isWide: Bool) {
        rawValue = scalar | (isWide ? Self.wide : 0)
    }

    init(internedAt index: Int, isWide: Bool) {
        rawValue = UInt32(index) | Self.interned | (isWide ? Self.wide : 0)
    }

    var isWide: Bool { rawValue & Self.wide != 0 && self != .unknown }
    var isInterned: Bool { rawValue & Self.interned != 0 && self != .unknown }
    /// The scalar of a glyph that isn't interned.
    var scalar: UInt32 { rawValue & 0x1f_ffff }
    /// The index of an interned character in its buffer.
    var index: Int { Int(rawValue & 0x1fff_ffff) }
}
