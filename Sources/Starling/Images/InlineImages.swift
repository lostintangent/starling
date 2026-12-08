import CoreGraphics
import Foundation
import ImageIO

extension TerminalImage {
    /// iTerm2's inline image of the part of this image that `part` covers, in cells from its top left: the whole
    /// PNG, or a PNG cropped from it, stretched to fill exactly the part's cells. It asks to leave the cursor where
    /// it was, which iTerm2 and WezTerm do. xterm.js moves it to the image's last row, which never scrolls the
    /// screen while the image fits on it. Nil when the part needs a crop of bytes ImageIO doesn't read.
    func inlineImage(showing part: Rect) -> [UInt8]? {
        let whole = part == Rect(origin: .zero, size: size)
        guard let png = whole ? png : InlineImages.crop(png, size: size, to: part) else { return nil }
        var bytes: [UInt8] = []
        bytes.append("\u{1b}]1337;File=inline=1;size=")
        bytes.append(decimal: png.count)
        bytes.append(";width=")
        bytes.append(decimal: part.size.columns)
        bytes.append(";height=")
        bytes.append(decimal: part.size.rows)
        bytes.append(";preserveAspectRatio=0;doNotMoveCursor=1:")
        bytes.append(contentsOf: Base64.encode(png))
        bytes.append(7)
        return bytes
    }
}

/// Decoding and cropping for inline images, with ImageIO and CoreGraphics.
enum InlineImages {
    /// The image in `data`, or nil when it isn't one ImageIO reads.
    static func decode(_ data: [UInt8]) -> CGImage? {
        data.withUnsafeBytes { bytes in CFDataCreate(nil, bytes.bindMemory(to: UInt8.self).baseAddress, data.count) }
            .flatMap { CGImageSourceCreateWithData($0, nil) }
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// The pixels of the image in `data` that fill `part` of its `size` in cells, as a PNG of their own.
    static func crop(_ data: [UInt8], size: Size, to part: Rect) -> [UInt8]? {
        guard let image = decode(data), size.columns > 0, size.rows > 0 else { return nil }
        let left = image.width * part.minColumn / size.columns, right = image.width * part.maxColumn / size.columns
        let top = image.height * part.minRow / size.rows, bottom = image.height * part.maxRow / size.rows
        guard right > left, bottom > top,
              let cropped = image.cropping(to: CGRect(x: left, y: top, width: right - left, height: bottom - top)),
              let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, cropped, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return [UInt8](UnsafeBufferPointer(start: CFDataGetBytePtr(output), count: CFDataGetLength(output)))
    }
}
