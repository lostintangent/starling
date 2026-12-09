import Synchronization

/// A picture the terminal draws in a box of cells: PNG bytes the app made for that box at the terminal's cell size,
/// transparent wherever the picture is. Where the terminal draws kitty graphics, Starling sends it once, before the
/// first frame that shows it. Everywhere else it draws as half blocks.
public final class TerminalImage: Hashable, Sendable {
    /// The number the terminal knows the image by, which its placeholder cells carry in their 24-bit ink. Numbers
    /// run from 1 to 16,777,215, then start again at 1.
    public let id: UInt32
    public let png: [UInt8]
    /// The cells the image fills.
    public let size: Size
    /// The bytes a terminal keeps for the image: four for each pixel, since it keeps it decoded.
    let storedBytes: Int

    public init(png: [UInt8], size: Size) {
        id = UInt32(Self.count.wrappingAdd(1, ordering: .relaxed).oldValue % 0xff_ffff) + 1
        self.png = png
        self.size = size
        storedBytes = Self.pixels(inPNG: png).map { $0 * 4 } ?? png.count
    }

    private static let count = Atomic<UInt64>(0)

    /// The width times the height a PNG's header gives, or nil if the bytes don't start as a PNG does.
    private static func pixels(inPNG png: [UInt8]) -> Int? {
        guard png.count >= 24, png[12..<16].elementsEqual("IHDR".utf8) else { return nil }
        func number(at offset: Int) -> Int { png[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) } }
        return number(at: 16) * number(at: 20)
    }

    /// The image as half blocks' pixels, decoded once on first use.
    var halfBlocks: [UInt32]? {
        decoded.withLock { pixels in
            if pixels == nil { pixels = HalfBlocks.pixels(of: png, size: size) ?? [] }
            return pixels!.isEmpty ? nil : pixels
        }
    }

    private let decoded = Mutex<[UInt32]?>(nil)

    public static func == (lhs: TerminalImage, rhs: TerminalImage) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// The ink a placeholder cell of this image carries: its id in 24 bits.
    var color: Color {
        .rgb(UInt8(truncatingIfNeeded: id >> 16), UInt8(truncatingIfNeeded: id >> 8), UInt8(truncatingIfNeeded: id))
    }

    /// The kitty graphics commands that send the image and give it a virtual placement its size, for Unicode
    /// placeholders to show. The PNG goes in base64 chunks of 4,096 bytes, and the terminal answers nothing.
    func transmission(throughTmux: Bool = false) -> [UInt8] {
        var bytes: [UInt8] = []
        let encoded = Base64.encode(png)
        let chunk = 4096
        var start = 0
        repeat {
            let end = min(encoded.count, start + chunk)
            var command: [UInt8] = []
            command.append("\u{1b}_G")
            if start == 0 {
                command.append("a=T,U=1,f=100,q=2,i=")
                command.append(decimal: Int(id))
                command.append(",c=")
                command.append(decimal: size.columns)
                command.append(",r=")
                command.append(decimal: size.rows)
                command.append(",")
            }
            command.append(end < encoded.count ? "m=1;" : "m=0;")
            command.append(contentsOf: encoded[start..<end])
            command.append("\u{1b}\\")
            Self.append(command, throughTmux: throughTmux, to: &bytes)
            start = end
        } while start < encoded.count
        return bytes
    }

    /// The kitty graphics command that deletes the image with `id` and frees what the terminal kept for it.
    static func deletion(of id: UInt32, throughTmux: Bool = false) -> [UInt8] {
        var command: [UInt8] = []
        command.append("\u{1b}_Ga=d,d=I,q=2,i=")
        command.append(decimal: Int(id))
        command.append("\u{1b}\\")
        var bytes: [UInt8] = []
        append(command, throughTmux: throughTmux, to: &bytes)
        return bytes
    }

    /// Appends a command, or, through tmux, its passthrough.
    private static func append(_ command: [UInt8], throughTmux: Bool, to bytes: inout [UInt8]) {
        bytes.append(contentsOf: throughTmux ? passthrough(command) : command)
    }

    /// A command in tmux's passthrough: with each Esc doubled, which tmux hands to the terminal outside it.
    static func passthrough(_ command: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.append("\u{1b}Ptmux;")
        for byte in command {
            if byte == 0x1b { bytes.append(0x1b) }
            bytes.append(byte)
        }
        bytes.append("\u{1b}\\")
        return bytes
    }

    /// The placeholder for the image's cell at `row` and `column`: U+10EEEE with a diacritic for each.
    func placeholder(row: Int, column: Int) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(Unicode.Scalar(0x10eeee)!)
        scalars.append(Unicode.Scalar(Diacritics.values[min(row, Diacritics.values.count - 1)])!)
        scalars.append(Unicode.Scalar(Diacritics.values[min(column, Diacritics.values.count - 1)])!)
        return String(scalars)
    }
}

extension Diacritics {
    /// The number each diacritic counts, for reading a placeholder's row and column back.
    static let numbers: [UInt32: Int] = Dictionary(uniqueKeysWithValues: values.enumerated().map { ($1, $0) })
}

/// Base64, for the bytes of an image.
enum Base64 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)

    static func encode(_ bytes: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity((bytes.count + 2) / 3 * 4)
        var index = 0
        while index + 3 <= bytes.count {
            let value = UInt32(bytes[index]) << 16 | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2])
            for shift in [18, 12, 6, 0] { output.append(alphabet[Int(value >> UInt32(shift) & 63)]) }
            index += 3
        }
        let remaining = bytes.count - index
        if remaining > 0 {
            let value = UInt32(bytes[index]) << 16 | (remaining == 2 ? UInt32(bytes[index + 1]) << 8 : 0)
            output.append(alphabet[Int(value >> 18 & 63)])
            output.append(alphabet[Int(value >> 12 & 63)])
            output.append(remaining == 2 ? alphabet[Int(value >> 6 & 63)] : UInt8(ascii: "="))
            output.append(UInt8(ascii: "="))
        }
        return output
    }
}
