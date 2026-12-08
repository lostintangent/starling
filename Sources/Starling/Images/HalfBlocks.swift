import CoreGraphics
import ImageIO

/// An image as half blocks, for terminals that draw no images: each cell is two pixels, the top in its ink under `▀`
/// and the bottom in its fill, so a thumbnail reads at a glance anywhere. Decoding uses ImageIO, and scaling
/// CoreGraphics.
enum HalfBlocks {
    /// The image's pixels at a cell's width and half its height, row after row, as red, green, blue and alpha, or nil
    /// when the bytes aren't an image ImageIO reads.
    static func pixels(of data: [UInt8], size: Size) -> [UInt32]? {
        let width = size.columns, height = size.rows * 2
        guard width > 0, height > 0,
              let source = data.withUnsafeBytes({ bytes in
                  CFDataCreate(nil, bytes.bindMemory(to: UInt8.self).baseAddress, data.count)
              }).flatMap({ CGImageSourceCreateWithData($0, nil) }),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        var pixels = [UInt32](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// Draws `pixels` in `region`, a cell for each column and two rows of pixels. A half that's mostly transparent
    /// shows what's beneath.
    static func draw(_ pixels: [UInt32], size: Size, in region: Region) {
        func color(_ pixel: UInt32) -> Color? {
            // The context's bytes are red, green, blue, then alpha, premultiplied.
            let red = UInt8(truncatingIfNeeded: pixel), green = UInt8(truncatingIfNeeded: pixel >> 8)
            let blue = UInt8(truncatingIfNeeded: pixel >> 16), alpha = UInt8(truncatingIfNeeded: pixel >> 24)
            guard alpha >= 128 else { return nil }
            func unpremultiply(_ channel: UInt8) -> UInt8 { UInt8(min(255, Int(channel) * 255 / Int(alpha))) }
            return .rgb(unpremultiply(red), unpremultiply(green), unpremultiply(blue))
        }
        for row in 0..<min(size.rows, region.size.rows) {
            for column in 0..<min(size.columns, region.size.columns) {
                let top = color(pixels[row * 2 * size.columns + column])
                let bottom = color(pixels[(row * 2 + 1) * size.columns + column])
                let point = Point(column: column, row: row)
                switch (top, bottom) {
                case let (top?, bottom?):
                    region.draw("▀", at: point, style: region.style.foreground(top).background(bottom))
                case let (top?, nil):
                    region.draw("▀", at: point, style: region.style.foreground(top))
                case let (nil, bottom?):
                    region.draw("▄", at: point, style: region.style.foreground(bottom))
                case (nil, nil):
                    break
                }
            }
        }
    }
}
