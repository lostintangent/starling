/// A cell's ink or fill: the terminal's own, one of its 256 palette entries, or an exact color.
public enum Color: Hashable, Sendable {
    /// The terminal's own foreground or background.
    case `default`
    /// An entry of the terminal's palette. The first 16 are the ANSI colors, which follow the terminal's theme.
    case palette(UInt8)
    case rgb(UInt8, UInt8, UInt8)

    /// The color whose red, green and blue are written as six hexadecimal digits, as in 0xf5a623.
    public init(hex: UInt32) {
        self = .rgb(UInt8(truncatingIfNeeded: hex >> 16), UInt8(truncatingIfNeeded: hex >> 8),
                    UInt8(truncatingIfNeeded: hex))
    }
}

/// How many colors a terminal draws. A renderer brings each color down to the nearest the terminal has.
public enum ColorDepth: Int, Hashable, Sendable, Comparable {
    /// No color at all, for `NO_COLOR`. Bold, italic and the other attributes still draw.
    case none
    /// The 16 ANSI colors.
    case ansi
    /// The 256-color palette.
    case palette
    /// Any color, in 24 bits.
    case truecolor

    public static func < (lhs: ColorDepth, rhs: ColorDepth) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Whether a terminal's colors are light on dark or dark on light.
public enum ColorScheme: Hashable, Sendable {
    case dark, light

    /// Light or dark as a background is: light when it's lighter than middle gray.
    package init(background: Color) {
        guard case .rgb(let red, let green, let blue) = background else {
            self = .dark
            return
        }
        // Rec. 709's weights, on the gamma-encoded channels, which is enough to tell light from dark.
        let lightness = 0.2126 * Double(red) + 0.7152 * Double(green) + 0.0722 * Double(blue)
        self = lightness > 127.5 ? .light : .dark
    }

    /// The ink a terminal of this scheme usually draws with, for one that doesn't say its own.
    package var ink: (UInt8, UInt8, UInt8) { self == .dark ? (0xf2, 0xf2, 0xf2) : (0x1d, 0x1d, 0x1f) }
    /// The fill a terminal of this scheme usually has, for one that doesn't say its own.
    package var paper: (UInt8, UInt8, UInt8) { self == .dark ? (0x1e, 0x1e, 0x1e) : (0xff, 0xff, 0xff) }
}

extension Color {
    /// The nearest color a terminal of `depth` draws, or the terminal's own where it draws none.
    package func reduced(to depth: ColorDepth) -> Color {
        switch (self, depth) {
        case (.default, _), (_, .truecolor): self
        case (_, .none): .default
        case (.palette(let index), .palette): .palette(index)
        case (.palette(let index), .ansi): index < 16 ? self : .palette(Self.nearestANSI(to: Self.rgb(ofPalette: index)))
        case (.rgb(let r, let g, let b), .palette): .palette(Self.nearestPalette(to: (r, g, b)))
        case (.rgb(let r, let g, let b), .ansi): .palette(Self.nearestANSI(to: (r, g, b)))
        }
    }

    /// The xterm palette's channel levels for its 6 by 6 by 6 cube.
    private static let cubeLevels: InlineArray<6, Int> = [0, 95, 135, 175, 215, 255]

    /// The colors xterm gives the ANSI 16, which stand in for the terminal's theme when choosing among them.
    private static let ansiColors: InlineArray<16, (Int, Int, Int)> = [
        (0, 0, 0), (205, 0, 0), (0, 205, 0), (205, 205, 0), (0, 0, 238), (205, 0, 205), (0, 205, 205), (229, 229, 229),
        (127, 127, 127), (255, 0, 0), (0, 255, 0), (255, 255, 0), (92, 92, 255), (255, 0, 255), (0, 255, 255),
        (255, 255, 255),
    ]

    static func rgb(ofPalette index: UInt8) -> (UInt8, UInt8, UInt8) {
        let index = Int(index)
        if index < 16 {
            let (r, g, b) = ansiColors[index]
            return (UInt8(r), UInt8(g), UInt8(b))
        }
        if index >= 232 {
            let level = UInt8(8 + (index - 232) * 10)
            return (level, level, level)
        }
        let cube = index - 16
        return (UInt8(cubeLevels[cube / 36]), UInt8(cubeLevels[cube / 6 % 6]), UInt8(cubeLevels[cube % 6]))
    }

    private static func nearestPalette(to color: (UInt8, UInt8, UInt8)) -> UInt8 {
        let (r, g, b) = (Int(color.0), Int(color.1), Int(color.2))
        func level(_ channel: Int) -> Int {
            channel < 48 ? 0 : channel < 115 ? 1 : (channel - 35) / 40
        }
        let cube = (level(r), level(g), level(b))
        let cubeColor = (cubeLevels[cube.0], cubeLevels[cube.1], cubeLevels[cube.2])
        let gray = min(23, max(0, ((r + g + b) / 3 - 3) / 10))
        let grayLevel = 8 + gray * 10
        let cubeDistance = distance((r, g, b), cubeColor)
        let grayDistance = distance((r, g, b), (grayLevel, grayLevel, grayLevel))
        return grayDistance < cubeDistance ? UInt8(232 + gray) : UInt8(16 + cube.0 * 36 + cube.1 * 6 + cube.2)
    }

    private static func nearestANSI(to color: (UInt8, UInt8, UInt8)) -> UInt8 {
        var best = 0, bestDistance = Int.max
        for index in 0..<16 {
            let candidate = distance((Int(color.0), Int(color.1), Int(color.2)), ansiColors[index])
            if candidate < bestDistance { (best, bestDistance) = (index, candidate) }
        }
        return UInt8(best)
    }

    /// The squared distance between two colors, weighted for how the eye sees red, green and blue.
    private static func distance(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Int {
        let (dr, dg, db) = (a.0 - b.0, a.1 - b.1, a.2 - b.2)
        return 2 * dr * dr + 4 * dg * dg + 3 * db * db
    }
}

extension Color {
    /// The red, green and blue this color draws as, where the terminal's own colors are `foreground` or
    /// `background`.
    package func components(default: (UInt8, UInt8, UInt8)) -> (UInt8, UInt8, UInt8) {
        switch self {
        case .default: `default`
        case .palette(let index): Self.rgb(ofPalette: index)
        case .rgb(let red, let green, let blue): (red, green, blue)
        }
    }

    /// The color `amount` of the way from `start` to `end`, where 0 is `start` and 1 is `end`.
    static func mix(_ start: (UInt8, UInt8, UInt8), _ end: (UInt8, UInt8, UInt8), by amount: Double) -> Color {
        let amount = min(1, max(0, amount))
        func channel(_ a: UInt8, _ b: UInt8) -> UInt8 {
            UInt8((Double(a) + (Double(b) - Double(a)) * amount).rounded())
        }
        return .rgb(channel(start.0, end.0), channel(start.1, end.1), channel(start.2, end.2))
    }
}
