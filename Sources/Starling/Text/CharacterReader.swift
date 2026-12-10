/// A character as a terminal draws it, as what it's made of.
enum TerminalCharacter {
    /// An ASCII character: a printable one, or a control, which `\r\n` stands for too.
    case ascii(UInt8)
    /// A character that's one scalar.
    case scalar(Unicode.Scalar)
    /// A character of several scalars, where it is in the text it's read from, and its width.
    case cluster(Range<String.Index>, width: Int)

    /// The columns it takes.
    var width: Int {
        switch self {
        case .ascii(let byte): byte &- 0x20 < 0x5f ? 1 : 0
        case .scalar(let scalar): ColumnWidth.isControl(scalar.value) ? 0 : ColumnWidth.of(scalar)
        case .cluster(_, let width): width
        }
    }

    /// Whether it ends a line, as `Character.isNewline` says. Every newline is a character of its own, but for
    /// `\r\n`.
    var isNewline: Bool {
        switch self {
        case .ascii(let byte): byte &- 0x0a < 4
        case .scalar(let scalar): scalar.value == 0x85 || scalar.value &- 0x2028 < 2
        case .cluster: false
        }
    }
}

/// A string's characters read from its UTF-8, for code that measures, wraps or draws a lot of text. ASCII, and the
/// characters a single scalar always makes, come straight from the bytes. Only the rest, such as an accented letter, a
/// flag or an emoji sequence, go through Swift's grapheme breaking, with one iterator for each run of them.
struct CharacterReader {
    let text: Substring
    let bytes: UnsafeBufferPointer<UInt8>
    /// Where the next character starts in the UTF-8.
    private(set) var offset = 0
    /// Where `offset` is in the text while it's reading a run of characters that need grapheme breaking.
    private var run: String.Index?

    /// A reader of `text`, whose UTF-8 is `bytes`, from `offset` bytes in, where a character starts.
    init(_ text: Substring, utf8 bytes: UnsafeBufferPointer<UInt8>, at offset: Int = 0) {
        self.text = text
        self.bytes = bytes
        self.offset = offset
    }

    /// Reads past the printable ASCII from here that's a character of its own, and returns how many bytes it was.
    mutating func readPrintableASCII() -> Int {
        let count = Self.printableASCII(in: bytes, from: offset)
        offset += count
        return count
    }

    /// How many bytes from `offset` are printable ASCII that's a character of its own, one column a byte.
    static func printableASCII(in bytes: UnsafeBufferPointer<UInt8>, from offset: Int) -> Int {
        var end = offset
        while end < bytes.count, bytes[end] &- 0x20 < 0x5f, end + 1 == bytes.count || bytes[end + 1] < 0x80 { end += 1 }
        return end - offset
    }

    /// The next character and how many bytes it takes, or nil at the end.
    mutating func next() -> (read: TerminalCharacter, length: Int)? {
        guard offset < bytes.count else { return nil }
        if run == nil, let read = readFromBytes() {
            offset += read.length
            return read
        }
        let start = run ?? text.utf8.index(text.startIndex, offsetBy: offset), end = text.index(after: start)
        let length = text.utf8.distance(from: start, to: end), first = offset
        offset += length
        // The run ends where the bytes can be read again, which is always where a character starts.
        run = offset == bytes.count || readFromBytes() != nil ? nil : end
        var scalars = UTF8Scalars(bytes: bytes[first..<offset])
        guard Self.length(of: bytes[first]) < length else {
            let scalar = scalars.next()!
            return (scalar.value < 0x80 ? .ascii(UInt8(scalar.value)) : .scalar(scalar), length)
        }
        return (.cluster(start..<end, width: ColumnWidth.of(scalars: IteratorSequence(scalars))), length)
    }

    /// The character at `offset` when it's read from the bytes alone: ASCII that no later scalar joins, or a scalar
    /// that's a character of its own whatever came before it, followed by one that can't join it either.
    private func readFromBytes() -> (read: TerminalCharacter, length: Int)? {
        let byte = bytes[offset], next = offset + 1 < bytes.count ? bytes[offset + 1] : 0
        if byte < 0x80 {
            // A control is a character of its own, and so is `\r\n`.
            if byte < 0x20 || byte == 0x7f { return (.ascii(byte), byte == 0x0d && next == 0x0a ? 2 : 1) }
            return next < 0x80 || Self.cannotJoin(at: offset + 1, of: bytes) ? (.ascii(byte), 1) : nil
        }
        guard let (scalar, length) = loneScalar(at: offset), Self.cannotJoin(at: offset + length, of: bytes) else {
            return nil
        }
        return (.scalar(scalar), length)
    }

    /// The scalar at `offset` when it's one no character can begin before or join from after, which holds for
    /// U+0080 to U+05FF, U+2000 to U+FFFF and U+12000 to U+3FFFF: none is a prepended mark, a Hangul jamo that
    /// joins, or a virama.
    private func loneScalar(at offset: Int) -> (Unicode.Scalar, Int)? {
        let lead = bytes[offset], remaining = bytes.count - offset
        func continuation(_ index: Int) -> UInt32 { UInt32(bytes[offset + index] & 0x3f) }
        switch lead {
        case 0xc2...0xd7 where remaining >= 2:
            return (Unicode.Scalar(UInt32(lead & 0x1f) << 6 | continuation(1))!, 2)
        case 0xe2...0xef where remaining >= 3:
            guard let scalar = Unicode.Scalar(UInt32(lead & 0x0f) << 12 | continuation(1) << 6 | continuation(2))
            else { return nil }
            return (scalar, 3)
        case 0xf0 where remaining >= 4 && bytes[offset + 1] >= 0x92:
            let value = continuation(1) << 12 | continuation(2) << 6 | continuation(3)
            return (Unicode.Scalar(value)!, 4)
        default:
            return nil
        }
    }

    /// Whether the character at `offset` can't join the one before it, which is ASCII or a lone scalar: the end,
    /// ASCII, a CJK ideograph, kana other than its combining marks, box drawing, or an emoji from U+1F000 to U+1FFFF
    /// but for a skin tone, which joins an emoji, and a regional indicator, which pairs with one.
    private static func cannotJoin(at offset: Int, of bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        guard offset < bytes.count else { return true }
        let lead = bytes[offset]
        if lead < 0x80 || lead &- 0xe4 < 6 { return true }
        guard offset + 2 < bytes.count else { return false }
        let second = bytes[offset + 1], third = bytes[offset + 2]
        switch lead {
        case 0xe2: return second == 0x94 || second == 0x95
        case 0xe3:
            // U+3041 to U+3096 and U+30A0 to U+30FF.
            let value = UInt32(second & 0x3f) << 6 | UInt32(third & 0x3f) | 0x3000
            return value &- 0x3041 < 0x56 || value &- 0x30a0 < 0x60
        case 0xf0:
            guard second == 0x9f, offset + 3 < bytes.count else { return false }
            let fourth = bytes[offset + 3]
            return !(third == 0x8f && fourth >= 0xbb) && !(third == 0x87 && fourth >= 0xa6)
        default: return false
        }
    }
}

extension StringProtocol {
    /// Runs `body` with a reader of the text's characters, reading a contiguous copy when the text isn't stored as
    /// UTF-8 already.
    func readingCharacters<Result>(_ body: (inout CharacterReader) -> Result) -> Result {
        if let result = utf8.withContiguousStorageIfAvailable({ bytes in
            var reader = CharacterReader(substring, utf8: bytes)
            return body(&reader)
        }) {
            return result
        }
        var copy = String(self)
        copy.makeContiguousUTF8()
        return copy.readingCharacters(body)
    }

    /// The text as a substring, which for a string or a substring, once specialized, costs nothing.
    var substring: Substring { (self as? String)?[...] ?? self as? Substring ?? Substring(String(self)) }
}

extension CharacterReader {
    /// How many bytes the UTF-8 scalar that starts with `lead` takes.
    static func length(of lead: UInt8) -> Int { lead < 0x80 ? 1 : lead < 0xe0 ? 2 : lead < 0xf0 ? 3 : 4 }
}

/// The scalars of valid UTF-8.
struct UTF8Scalars: IteratorProtocol {
    var bytes: Slice<UnsafeBufferPointer<UInt8>>

    mutating func next() -> Unicode.Scalar? {
        guard let lead = bytes.first else { return nil }
        let length = CharacterReader.length(of: lead)
        var value = length == 1 ? UInt32(lead) : UInt32(lead) & (0xff >> (length + 1))
        for index in bytes.startIndex + 1 ..< bytes.startIndex + length { value = value << 6 | UInt32(bytes[index] & 0x3f) }
        bytes = bytes.dropFirst(length)
        return Unicode.Scalar(value)
    }
}
