import Darwin
import Foundation
import Synchronization

/// Building the bytes Starling writes to a terminal: text, numbers and control sequences, appended to a buffer that
/// keeps its capacity from frame to frame.
extension [UInt8] {
    /// Appends ASCII text, such as the fixed part of a control sequence.
    mutating func append(_ text: StaticString) {
        text.withUTF8Buffer { append(contentsOf: $0) }
    }

    /// Appends a number in decimal.
    mutating func append(decimal value: Int) {
        guard value >= 10 else {
            append(UInt8(truncatingIfNeeded: value) &+ 0x30)
            return
        }
        var digits: InlineArray<20, UInt8> = .init(repeating: 0)
        var count = 0
        var remaining = value
        while remaining > 0 {
            digits[count] = UInt8(truncatingIfNeeded: remaining % 10) &+ 0x30
            remaining /= 10
            count += 1
        }
        while count > 0 {
            count -= 1
            append(digits[count])
        }
    }

    /// Appends a scalar in UTF-8.
    mutating func append(scalar value: UInt32) {
        switch value {
        case ..<0x80:
            append(UInt8(truncatingIfNeeded: value))
        case ..<0x800:
            append(UInt8(truncatingIfNeeded: 0xc0 | value >> 6))
            append(UInt8(truncatingIfNeeded: 0x80 | value & 0x3f))
        case ..<0x1_0000:
            append(UInt8(truncatingIfNeeded: 0xe0 | value >> 12))
            append(UInt8(truncatingIfNeeded: 0x80 | value >> 6 & 0x3f))
            append(UInt8(truncatingIfNeeded: 0x80 | value & 0x3f))
        default:
            append(UInt8(truncatingIfNeeded: 0xf0 | value >> 18))
            append(UInt8(truncatingIfNeeded: 0x80 | value >> 12 & 0x3f))
            append(UInt8(truncatingIfNeeded: 0x80 | value >> 6 & 0x3f))
            append(UInt8(truncatingIfNeeded: 0x80 | value & 0x3f))
        }
    }

    /// Appends bytes in base64, as an image, a notification or a copy travels in a control sequence.
    mutating func append(base64 bytes: some Sequence<UInt8>) {
        append(contentsOf: Data(bytes).base64EncodedData())
    }

    /// Appends text from elsewhere, such as a link, without its controls, so nothing it holds can end the sequence
    /// it's in or start one of its own.
    mutating func append(sanitized text: some StringProtocol) {
        for scalar in text.unicodeScalars where !ColumnWidth.isControl(scalar.value) {
            append(scalar: scalar.value)
        }
    }
}

extension StringProtocol {
    /// The text on one line, as a title or a notification from elsewhere goes to the terminal: each run of
    /// spaces, line breaks and controls is one space, and the marks that reorder text are gone, so nothing in it can
    /// end the sequence it's in, start one of its own, or make it read as something it doesn't say.
    var sanitized: String {
        var sanitized = String.UnicodeScalarView()
        var isSpaced = true
        for scalar in unicodeScalars where !reorderingMarks.contains(scalar.value) {
            if scalar.properties.isWhitespace || ColumnWidth.isControl(scalar.value) {
                if !isSpaced { sanitized.append(" ") }
                isSpaced = true
            } else {
                sanitized.append(scalar)
                isSpaced = false
            }
        }
        if sanitized.last == " " { sanitized.removeLast() }
        return String(sanitized)
    }
}

/// The marks that change the direction text reads in.
private let reorderingMarks: Set<UInt32> = [0x061c, 0x200e, 0x200f, 0x202a, 0x202b, 0x202c, 0x202d, 0x202e, 0x2066,
                                            0x2067, 0x2068, 0x2069]

/// Writes all of `bytes` to a file descriptor, through interruptions and partial writes. Returns false if the
/// descriptor fails, as it does once the terminal has gone.
@discardableResult
func writeAll(_ bytes: UnsafeRawBufferPointer, to descriptor: Int32) -> Bool {
    guard var base = bytes.baseAddress else { return true }
    var remaining = bytes.count
    while remaining > 0 {
        let written = write(descriptor, base, remaining)
        if written < 0 {
            if errno == EINTR || errno == EAGAIN { continue }
            return false
        }
        base += written
        remaining -= written
    }
    return true
}

/// Where Starling writes to the terminal: frames from the loop, queries from the reader, and a copy from the
/// clipboard. Each write goes out whole, one at a time, so they never interleave, and nothing goes out once it's
/// closed.
final class TerminalOutput: Sendable {
    private let descriptor: Mutex<Int32?>

    init(_ descriptor: Int32) {
        self.descriptor = Mutex(descriptor)
    }

    func write(_ bytes: [UInt8]) {
        descriptor.withLock { descriptor in
            guard let descriptor else { return }
            _ = bytes.withUnsafeBytes { writeAll($0, to: descriptor) }
        }
    }

    func close() {
        descriptor.withLock { descriptor in
            if let open = descriptor { Darwin.close(open) }
            descriptor = nil
        }
    }
}
