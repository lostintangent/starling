/// Reads what a terminal sends, byte by byte, into events for the app and replies for the terminal: keys in the
/// legacy encodings and the kitty keyboard protocol, SGR mouse reports, bracketed paste, focus, in-band resizes,
/// and the answers to the capability probe. A sequence may arrive across any number of reads.
struct InputDecoder {
    private enum State {
        case ground
        /// After an Esc, which may begin a sequence or be the Esc key.
        case escape
        case csi
        case ss3
        /// The body of an OSC, DCS, APC, PM or SOS string, which ends with ST or BEL.
        case string(StringKind)
        /// An Esc inside a string, which ST's backslash may follow.
        case stringEscape(StringKind)
        /// The bytes between bracketed paste's markers.
        case paste
        /// The three bytes of a legacy mouse report.
        case legacyMouse
    }

    private enum StringKind {
        case osc, dcs, apc, ignored
    }

    private var state = State.ground
    /// The parameter and intermediate bytes of the CSI being read, or the body of the string being read.
    private var sequence: [UInt8] = []
    /// Text bytes not yet formed into characters, which may end partway through a scalar.
    private var text: [UInt8] = []
    /// Whether an Esc came before the character being read, which makes it an Alt key.
    private var alt = false
    private var pasted: [UInt8] = []

    /// Whether the bytes so far end in an Esc that may still begin a sequence. If no more bytes come soon, `flush`
    /// reads it as the Esc key.
    var isPending: Bool {
        if case .escape = state { return true }
        return false
    }

    mutating func decode(_ bytes: some Sequence<UInt8>, into inputs: inout [Input]) {
        for byte in bytes { decode(byte, into: &inputs) }
        flushText(into: &inputs)
    }

    /// Reads a pending Esc as the Esc key.
    mutating func flush(into inputs: inout [Input]) {
        guard isPending else { return }
        state = .ground
        inputs.append(.event(.key(Key(.escape, alt ? [.alt] : []))))
        alt = false
    }

    private mutating func decode(_ byte: UInt8, into inputs: inout [Input]) {
        switch state {
        case .ground:
            if byte >= 0x20 && byte != 0x7f {
                // An Alt key takes one scalar, so the text after it is read on its own.
                if alt, !text.isEmpty, byte & 0xc0 != 0x80 { flushText(into: &inputs) }
                text.append(byte)
                return
            }
            flushText(into: &inputs)
            if byte == 0x1b {
                state = .escape
            } else {
                inputs.append(.event(.key(Self.controlKey(byte))))
            }
        case .escape:
            switch byte {
            case UInt8(ascii: "["): begin(.csi)
            case UInt8(ascii: "O"): begin(.ss3)
            case UInt8(ascii: "]"): begin(.string(.osc))
            case UInt8(ascii: "P"): begin(.string(.dcs))
            case UInt8(ascii: "_"): begin(.string(.apc))
            case UInt8(ascii: "^"), UInt8(ascii: "X"): begin(.string(.ignored))
            case 0x1b:
                inputs.append(.event(.key(Key(.escape, alt ? [.alt] : []))))
                alt = false
            case 0x00..<0x20, 0x7f:
                var key = Self.controlKey(byte)
                key.modifiers.insert(.alt)
                inputs.append(.event(.key(key)))
                state = .ground
                alt = false
            default:
                alt = true
                state = .ground
                decode(byte, into: &inputs)
            }
        case .csi:
            switch byte {
            case 0x20...0x3f:
                sequence.append(byte)
                // A sequence this long is noise, so give up on it.
                if sequence.count > 256 { state = .ground }
            case 0x40...0x7e:
                state = .ground
                dispatchCSI(final: byte, into: &inputs)
            case 0x1b:
                state = .escape
            default:
                state = .ground
            }
        case .ss3:
            state = .ground
            if let code = Self.ss3Keys[byte] { inputs.append(.event(.key(Key(code)))) }
        case .string(let kind):
            switch byte {
            case 0x07:
                state = .ground
                dispatchString(kind, into: &inputs)
            case 0x1b:
                state = .stringEscape(kind)
            default:
                if sequence.count < 4096 { sequence.append(byte) }
            }
        case .stringEscape(let kind):
            state = .ground
            dispatchString(kind, into: &inputs)
            if byte != UInt8(ascii: "\\") {
                state = .escape
                decode(byte, into: &inputs)
            }
        case .paste:
            pasted.append(byte)
            if byte == UInt8(ascii: "~"), pasted.count >= 6, pasted.suffix(6).elementsEqual(Self.pasteEnd) {
                pasted.removeLast(6)
                inputs.append(.event(.paste(String(decoding: pasted, as: UTF8.self))))
                pasted.removeAll(keepingCapacity: false)
                state = .ground
            }
        case .legacyMouse:
            sequence.append(byte)
            if sequence.count == 3 {
                state = .ground
                let button = Int(sequence[0]) - 32
                let column = Int(sequence[1]) - 33, row = Int(sequence[2]) - 33
                if let mouse = Self.mouse(button: button, column: column, row: row, released: button & 3 == 3) {
                    inputs.append(.event(.mouse(mouse)))
                }
            }
        }
    }

    private mutating func begin(_ next: State) {
        state = next
        sequence.removeAll(keepingCapacity: true)
    }

    /// Forms the text read so far into character keys, keeping back a scalar that hasn't fully arrived.
    private mutating func flushText(into inputs: inout [Input]) {
        guard !text.isEmpty else { return }
        var complete = text[...]
        // A scalar's bytes may span two reads, so hold back an unfinished one.
        if let lead = text.lastIndex(where: { $0 & 0xc0 != 0x80 }), !Self.isScalarComplete(text[lead...]) {
            complete = text[..<lead]
        }
        guard !complete.isEmpty else { return }
        for character in String(decoding: complete, as: UTF8.self) {
            inputs.append(.event(.key(Self.characterKey(character, alt: alt))))
            alt = false
        }
        text.removeFirst(complete.count)
    }

    private static func isScalarComplete(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard let lead = bytes.first else { return true }
        let length = lead < 0x80 ? 1 : lead >= 0xf0 ? 4 : lead >= 0xe0 ? 3 : lead >= 0xc0 ? 2 : 1
        return bytes.count >= length
    }

    private static func characterKey(_ character: Character, alt: Bool) -> Key {
        guard alt else { return Key(character) }
        // Alt with a capital letter is Alt and Shift with the letter, as the kitty protocol reports it.
        if character.isASCII, character.isUppercase, let lower = character.lowercased().first {
            return Key(lower, [.alt, .shift])
        }
        return Key(character, .alt)
    }

    // MARK: Control sequences

    /// A CSI's parameters: fields between semicolons, each holding numbers between colons, with 0 for an empty one.
    private static func fields(_ bytes: ArraySlice<UInt8>) -> [[Int]] {
        var fields: [[Int]] = [[0]]
        for byte in bytes {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                let digit = Int(byte - UInt8(ascii: "0"))
                let last = fields[fields.count - 1].count - 1
                fields[fields.count - 1][last] = min(fields[fields.count - 1][last] &* 10 &+ digit, 1 << 24)
            case UInt8(ascii: ";"): fields.append([0])
            case UInt8(ascii: ":"): fields[fields.count - 1].append(0)
            default: break
            }
        }
        return fields
    }

    private mutating func dispatchCSI(final: UInt8, into inputs: inout [Input]) {
        let marker = sequence.first.flatMap { (0x3c...0x3f).contains($0) ? $0 : nil }
        let parameters = sequence.drop(while: { (0x3c...0x3f).contains($0) }).prefix(while: { $0 < 0x3c || $0 > 0x3f })
        let intermediate = sequence.last.flatMap { (0x20...0x2f).contains($0) ? $0 : nil }
        let fields = Self.fields(parameters.filter { $0 >= 0x30 })
        let first = fields[0][0]
        func field(_ index: Int) -> Int { index < fields.count ? fields[index][0] : 0 }

        switch (marker, final) {
        case (UInt8(ascii: "<"), UInt8(ascii: "M")), (UInt8(ascii: "<"), UInt8(ascii: "m")):
            if let mouse = Self.mouse(button: first, column: field(1) - 1, row: field(2) - 1,
                                      released: final == UInt8(ascii: "m")) {
                inputs.append(.event(.mouse(mouse)))
            }
        case (UInt8(ascii: "?"), UInt8(ascii: "c")):
            inputs.append(.reply(.deviceAttributes(fields.map { $0[0] })))
        case (UInt8(ascii: "?"), UInt8(ascii: "y")) where intermediate == UInt8(ascii: "$"):
            inputs.append(.reply(.mode(first, setting: field(1))))
        case (UInt8(ascii: "?"), UInt8(ascii: "u")):
            inputs.append(.reply(.keyboardFlags(first)))
        case (UInt8(ascii: "?"), UInt8(ascii: "n")) where first == 997:
            if let scheme: ColorScheme = field(1) == 1 ? .dark : field(1) == 2 ? .light : nil {
                inputs.append(.event(.colorScheme(scheme)))
            }
        case (nil, UInt8(ascii: "~")):
            if first == 200 {
                state = .paste
                pasted.removeAll(keepingCapacity: true)
            } else if first == 27, fields.count >= 3, let scalar = Unicode.Scalar(field(2)) {
                // xterm's modifyOtherKeys: 27, the modifiers, then the key's character.
                if let key = Self.kittyKey(scalar.value, modifiers: Key.Modifiers(encoded: field(1))) {
                    inputs.append(.event(.key(key)))
                }
            } else if let code = Self.tildeKeys[first] {
                inputs.append(.event(.key(Key(code, Key.Modifiers(encoded: field(1))))))
            }
        case (nil, UInt8(ascii: "u")):
            // The kitty keyboard protocol: the key's code, then its modifiers and the event, where 3 is a release.
            guard fields.count < 2 || fields[1].count < 2 || fields[1][1] != 3 else { return }
            if let key = Self.kittyKey(UInt32(first), modifiers: Key.Modifiers(encoded: field(1))) {
                inputs.append(.event(.key(key)))
            }
        case (nil, UInt8(ascii: "I")):
            inputs.append(.event(.focus(true)))
        case (nil, UInt8(ascii: "O")):
            inputs.append(.event(.focus(false)))
        case (nil, UInt8(ascii: "t")) where first == 48:
            inputs.append(.event(.resize(Size(columns: field(2), rows: field(1)))))
        case (nil, UInt8(ascii: "t")) where first == 6:
            inputs.append(.reply(.cellPixels(Size(columns: field(2), rows: field(1)))))
        case (nil, UInt8(ascii: "M")) where parameters.isEmpty:
            begin(.legacyMouse)
        case (nil, UInt8(ascii: "Z")):
            inputs.append(.event(.key(Key(.tab, .shift))))
        case (nil, _):
            if let code = Self.letterKeys[final] {
                inputs.append(.event(.key(Key(code, Key.Modifiers(encoded: field(1))))))
            }
        default:
            break
        }
    }

    private mutating func dispatchString(_ kind: StringKind, into inputs: inout [Input]) {
        defer { sequence.removeAll(keepingCapacity: true) }
        switch kind {
        case .osc:
            // OSC 10 or 11, the slot, then the color, as in "11;rgb:1e1e/1e1e/2e2e".
            guard let separator = sequence.firstIndex(of: UInt8(ascii: ";")),
                  let slot = Int(String(decoding: sequence[..<separator], as: UTF8.self)), slot == 10 || slot == 11,
                  let color = Self.color(String(decoding: sequence[(separator + 1)...], as: UTF8.self))
            else { return }
            inputs.append(.reply(.color(slot: slot, color)))
        case .dcs:
            // XTVERSION's answer starts with ">|".
            guard sequence.starts(with: [UInt8(ascii: ">"), UInt8(ascii: "|")]) else { return }
            inputs.append(.reply(.version(String(decoding: sequence.dropFirst(2), as: UTF8.self))))
        case .apc:
            // The kitty graphics protocol's answer, such as "Gi=31;OK", "Gi=32,e=T,U=1;OK" or an error in place of OK.
            guard sequence.first == UInt8(ascii: "G"), let separator = sequence.firstIndex(of: UInt8(ascii: ";"))
            else { return }
            var keys: [String: String] = [:]
            for pair in sequence[sequence.index(after: sequence.startIndex)..<separator].split(separator: UInt8(ascii: ",")) {
                let parts = pair.split(separator: UInt8(ascii: "="), maxSplits: 1)
                if parts.count == 2 { keys[String(decoding: parts[0], as: UTF8.self)] = String(decoding: parts[1], as: UTF8.self) }
            }
            inputs.append(.reply(.graphics(keys: keys, ok: sequence[(separator + 1)...].elementsEqual("OK".utf8))))
        case .ignored:
            break
        }
    }

    /// A color as X11 writes it: "rgb:" with one to four hexadecimal digits a channel, or "#" with two.
    private static func color(_ text: String) -> Color? {
        if text.hasPrefix("rgb:") {
            let channels = text.dropFirst(4).split(separator: "/")
            guard channels.count == 3 else { return nil }
            var values: [UInt8] = []
            for channel in channels {
                guard (1...4).contains(channel.count), let value = Int(channel, radix: 16) else { return nil }
                let maximum = (1 << (4 * channel.count)) - 1
                values.append(UInt8((value * 255 + maximum / 2) / maximum))
            }
            return .rgb(values[0], values[1], values[2])
        }
        if text.hasPrefix("#"), text.count == 7, let value = UInt32(text.dropFirst(), radix: 16) {
            return Color(hex: value)
        }
        return nil
    }

    // MARK: Tables

    private static let pasteEnd: [UInt8] = Array("\u{1b}[201~".utf8)

    /// A C0 control or delete on its own, which is Control with a key, or a key of its own.
    private static func controlKey(_ byte: UInt8) -> Key {
        switch byte {
        case 0x00: Key(" ", .control)
        case 0x08: Key(.backspace, .control)
        case 0x09: Key(.tab)
        case 0x0d: Key(.enter)
        case 0x1b: Key(.escape)
        case 0x7f: Key(.backspace)
        case 0x01...0x1a: Key(Character(Unicode.Scalar(byte + 0x60)), .control)
        default: Key(Character(Unicode.Scalar(byte + 0x40)), .control)
        }
    }

    /// The keys that a CSI ending in a letter names, with 1 and the modifiers as its parameters.
    private static let letterKeys: [UInt8: Key.Code] = [
        UInt8(ascii: "A"): .up, UInt8(ascii: "B"): .down, UInt8(ascii: "C"): .right, UInt8(ascii: "D"): .left,
        UInt8(ascii: "F"): .end, UInt8(ascii: "H"): .home,
        UInt8(ascii: "P"): .function(1), UInt8(ascii: "Q"): .function(2), UInt8(ascii: "R"): .function(3),
        UInt8(ascii: "S"): .function(4),
    ]

    /// The keys that SS3 names, which terminals send for F1 to F4 and in application cursor mode.
    private static let ss3Keys: [UInt8: Key.Code] = [
        UInt8(ascii: "A"): .up, UInt8(ascii: "B"): .down, UInt8(ascii: "C"): .right, UInt8(ascii: "D"): .left,
        UInt8(ascii: "F"): .end, UInt8(ascii: "H"): .home, UInt8(ascii: "M"): .enter,
        UInt8(ascii: "P"): .function(1), UInt8(ascii: "Q"): .function(2), UInt8(ascii: "R"): .function(3),
        UInt8(ascii: "S"): .function(4),
    ]

    /// The keys that a CSI ending in a tilde names by its first parameter.
    private static let tildeKeys: [Int: Key.Code] = [
        1: .home, 2: .insert, 3: .delete, 4: .end, 5: .pageUp, 6: .pageDown, 7: .home, 8: .end,
        11: .function(1), 12: .function(2), 13: .function(3), 14: .function(4), 15: .function(5),
        17: .function(6), 18: .function(7), 19: .function(8), 20: .function(9), 21: .function(10),
        23: .function(11), 24: .function(12), 25: .function(13), 26: .function(14), 28: .function(15),
        29: .function(16), 31: .function(17), 32: .function(18), 33: .function(19), 34: .function(20),
    ]

    /// The kitty keyboard protocol's codes for keys that aren't characters, in its private use area.
    private static let kittyKeys: [UInt32: Key.Code] = {
        var keys: [UInt32: Key.Code] = [
            27: .escape, 13: .enter, 9: .tab, 127: .backspace, 8: .backspace,
            57414: .enter, 57417: .left, 57418: .right, 57419: .up, 57420: .down, 57421: .pageUp,
            57422: .pageDown, 57423: .home, 57424: .end, 57425: .insert, 57426: .delete,
        ]
        for number in 13...35 { keys[UInt32(57376 + number - 13)] = .function(number) }
        let keypad = Array("0123456789./*-+").map { Key.Code.character($0) }
        for (offset, code) in keypad.enumerated() { keys[UInt32(57399 + offset)] = code }
        keys[57415] = .character("=")
        keys[57416] = .character(",")
        return keys
    }()

    /// The key for a kitty keyboard code, or nil for one Starling doesn't read, such as a modifier on its own.
    private static func kittyKey(_ code: UInt32, modifiers: Key.Modifiers) -> Key? {
        if let named = kittyKeys[code] { return Key(named, modifiers) }
        guard let scalar = Unicode.Scalar(code), !(0xe000...0xf8ff).contains(code), code >= 0x20 else { return nil }
        var character = Character(scalar)
        var modifiers = modifiers
        // Shift alone with a character is the shifted character, as typing it would send.
        if modifiers == .shift, let upper = character.uppercased().first, upper != character {
            character = upper
            modifiers = []
        }
        return Key(character, modifiers)
    }

    /// The mouse report for an SGR or legacy button code, which packs the button, the modifiers, motion and the
    /// wheel into one number.
    private static func mouse(button code: Int, column: Int, row: Int, released: Bool) -> Mouse? {
        var modifiers: Key.Modifiers = []
        if code & 4 != 0 { modifiers.insert(.shift) }
        if code & 8 != 0 { modifiers.insert(.alt) }
        if code & 16 != 0 { modifiers.insert(.control) }
        let position = Point(column: max(0, column), row: max(0, row))
        let low = code & 3
        let button: Mouse.Button = switch low + (code & 128 != 0 ? 8 : 0) {
        case 0: .left
        case 1: .middle
        case 2: .right
        case let number: .other(number)
        }
        let action: Mouse.Action
        if code & 64 != 0 {
            action = .scroll([.up, .down, .left, .right][low])
        } else if code & 32 != 0 {
            action = low == 3 && code & 128 == 0 ? .move : .drag(button)
        } else if released {
            action = .release(low == 3 ? .other(3) : button)
        } else {
            action = .press(button)
        }
        return Mouse(action, at: position, modifiers: modifiers)
    }
}
