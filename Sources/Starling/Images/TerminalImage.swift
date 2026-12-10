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
        var bytes: [UInt8] = [], encoded: [UInt8] = []
        encoded.append(base64: png)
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
        bytes.append(contentsOf: throughTmux ? TmuxClient.passthrough(command) : command)
    }

    /// The placeholder for the image's cell at `row` and `column`: U+10EEEE with a diacritic for each.
    static func placeholder(row: Int, column: Int) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(Unicode.Scalar(0x10eeee)!)
        scalars.append(Unicode.Scalar(Diacritics.values[min(row, Diacritics.values.count - 1)])!)
        scalars.append(Unicode.Scalar(Diacritics.values[min(column, Diacritics.values.count - 1)])!)
        return String(scalars)
    }
}
