import Testing
@testable import Starling

@Suite struct InputDecoderTests {
    /// Decodes `chunks` one read at a time, then flushes a pending Esc, as the terminal does when no more bytes come.
    private func decode(_ chunks: String...) -> [Input] {
        var decoder = InputDecoder()
        var inputs: [Input] = []
        for chunk in chunks { decoder.decode(Array(chunk.utf8), into: &inputs) }
        decoder.flush(into: &inputs)
        return inputs
    }

    @Test(arguments: [
        // Text, and the controls that are keys of their own.
        ("a", Key("a")), ("é", Key("é")), ("👩‍💻", Key("👩‍💻")), ("\r", Key(.enter)), ("\t", Key(.tab)),
        ("\u{7f}", Key(.backspace)), ("\u{8}", Key(.backspace, .control)), ("\u{1b}", Key(.escape)),
        // Control with a letter, and the rest of the C0 controls.
        ("\u{0b}", Key("k", .control)), ("\n", Key("j", .control)), ("\u{0}", Key(" ", .control)),
        ("\u{1f}", Key("_", .control)),
        // Alt as an Esc before the key.
        ("\u{1b}n", Key("n", .alt)), ("\u{1b}N", Key("n", [.alt, .shift])), ("\u{1b}\r", Key(.enter, .alt)),
        ("\u{1b}\u{7f}", Key(.backspace, .alt)),
        // CSI with a letter, with and without modifiers.
        ("\u{1b}[A", Key(.up)), ("\u{1b}[1;3A", Key(.up, .alt)), ("\u{1b}[1;5D", Key(.left, .control)),
        ("\u{1b}[H", Key(.home)), ("\u{1b}[F", Key(.end)), ("\u{1b}[Z", Key(.tab, .shift)),
        ("\u{1b}[1;2P", Key(.function(1), .shift)), ("\u{1b}[1;5R", Key(.function(3), .control)),
        // CSI with a tilde.
        ("\u{1b}[3~", Key(.delete)), ("\u{1b}[5~", Key(.pageUp)), ("\u{1b}[6;5~", Key(.pageDown, .control)),
        ("\u{1b}[15~", Key(.function(5))), ("\u{1b}[24~", Key(.function(12))), ("\u{1b}[2~", Key(.insert)),
        // SS3.
        ("\u{1b}OP", Key(.function(1))), ("\u{1b}OA", Key(.up)), ("\u{1b}OM", Key(.enter)),
        // The kitty keyboard protocol.
        ("\u{1b}[27u", Key(.escape)), ("\u{1b}[13;2u", Key(.enter, .shift)), ("\u{1b}[13;3u", Key(.enter, .alt)),
        ("\u{1b}[107;5u", Key("k", .control)), ("\u{1b}[110;3u", Key("n", .alt)),
        ("\u{1b}[97;6u", Key("a", [.control, .shift])), ("\u{1b}[97;2u", Key("A")), ("\u{1b}[9;5u", Key(.tab, .control)),
        ("\u{1b}[127;5u", Key(.backspace, .control)), ("\u{1b}[57414u", Key(.enter)), ("\u{1b}[57376u", Key(.function(13))),
        ("\u{1b}[106;9u", Key("j", .super)), ("\u{1b}[97;5:1u", Key("a", .control)),
        // ⌘ with the arrows, where a terminal sends it as the kitty protocol and xterm number it, its eighth
        // modifier, as kitty does, and Ghostty for ⇧⌘. Ghostty sends ⌘← and ⌘→ as ⌃A and ⌃E.
        ("\u{1b}[1;9D", Key(.left, .super)), ("\u{1b}[1;10C", Key(.right, [.shift, .super])),
        ("\u{1b}[1;9A", Key(.up, .super)), ("\u{1b}[1;10B", Key(.down, [.shift, .super])),
        ("\u{1}", Key("a", .control)), ("\u{5}", Key("e", .control)), ("\u{1b}[127;9u", Key(.backspace, .super)),
        // Home and End, as CSI, SS3, and the VT220's and rxvt's numbers, with Shift and Control.
        ("\u{1b}OH", Key(.home)), ("\u{1b}OF", Key(.end)), ("\u{1b}[1~", Key(.home)), ("\u{1b}[4~", Key(.end)),
        ("\u{1b}[7~", Key(.home)), ("\u{1b}[8~", Key(.end)), ("\u{1b}[1;2H", Key(.home, .shift)),
        ("\u{1b}[1;5F", Key(.end, .control)),
        // xterm's modifyOtherKeys.
        ("\u{1b}[27;2;13~", Key(.enter, .shift)),
    ] as [(String, Key)])
    func readsAKey(bytes: String, key: Key) {
        #expect(decode(bytes) == [.event(.key(key))])
    }

    @Test func readsTwoEscsAsTwoKeys() {
        #expect(decode("\u{1b}\u{1b}") == [.event(.key(Key(.escape))), .event(.key(Key(.escape)))])
    }

    @Test func ignoresKeyReleasesAndModifiersAlone() {
        #expect(decode("\u{1b}[97;5:3u", "\u{1b}[57441;2u") == [])
    }

    @Test func readsSequencesSplitAcrossReads() {
        #expect(decode("\u{1b}", "[", "1;5", "A") == [.event(.key(Key(.up, .control)))])
        let split = Array("中".utf8)
        var decoder = InputDecoder()
        var inputs: [Input] = []
        decoder.decode(split[..<1], into: &inputs)
        decoder.decode(split[1...], into: &inputs)
        #expect(inputs == [.event(.key(Key("中")))])
    }

    @Test func anEscWithNothingAfterItWaitsToBeTheKey() {
        var decoder = InputDecoder()
        var inputs: [Input] = []
        decoder.decode(Array("x\u{1b}".utf8), into: &inputs)
        #expect(inputs == [.event(.key(Key("x")))])
        #expect(decoder.isPending)
        decoder.flush(into: &inputs)
        #expect(inputs.last == .event(.key(Key(.escape))))
        #expect(!decoder.isPending)
    }

    @Test func readsTypingAsOneKeyACharacter() {
        #expect(decode("hi 👋🏽") == [Key("h"), Key("i"), Key(" "), Key("👋🏽")].map { .event(.key($0)) })
    }

    @Test func readsBracketedPasteWholeAcrossReads() {
        let inputs = decode("\u{1b}[200~line one\r", "\u{1b}[A tab\there\u{1b}[20", "1~k")
        let expected: [Event] = [.paste("line one\r\u{1b}[A tab\there"), .key(Key("k"))]
        #expect(inputs == expected.map(Input.event))
    }

    @Test(arguments: [
        ("\u{1b}[<0;5;3M", Mouse(.press(.left), at: Point(column: 4, row: 2))),
        ("\u{1b}[<0;5;3m", Mouse(.release(.left), at: Point(column: 4, row: 2))),
        ("\u{1b}[<2;1;1M", Mouse(.press(.right), at: .zero)),
        ("\u{1b}[<32;10;4M", Mouse(.drag(.left), at: Point(column: 9, row: 3))),
        ("\u{1b}[<35;10;4M", Mouse(.move, at: Point(column: 9, row: 3))),
        ("\u{1b}[<64;7;8M", Mouse(.scroll(.up), at: Point(column: 6, row: 7))),
        ("\u{1b}[<65;7;8M", Mouse(.scroll(.down), at: Point(column: 6, row: 7))),
        ("\u{1b}[<20;2;2M", Mouse(.press(.left), at: Point(column: 1, row: 1), modifiers: [.shift, .control])),
        ("\u{1b}[M !!", Mouse(.press(.left), at: .zero)),
    ] as [(String, Mouse)])
    func readsTheMouse(bytes: String, mouse: Mouse) {
        #expect(decode(bytes) == [.event(.mouse(mouse))])
    }

    @Test func readsFocusResizesAndColorSchemes() {
        let focus: [Event] = [.focus(true), .focus(false)]
        #expect(decode("\u{1b}[I", "\u{1b}[O") == focus.map(Input.event))
        let resize: [Event] = [.resize(Size(columns: 120, rows: 40))]
        #expect(decode("\u{1b}[48;40;120;800;1920t") == resize.map(Input.event))
        let schemes: [Event] = [.colorScheme(.dark), .colorScheme(.light)]
        #expect(decode("\u{1b}[?997;1n", "\u{1b}[?997;2n") == schemes.map(Input.event))
    }

    @Test func readsTheProbesReplies() {
        let replies = decode(
            "\u{1b}[?2026;2$y", "\u{1b}[?1u", "\u{1b}_Gi=31;OK\u{1b}\\", "\u{1b}_Gi=31;ENOENT:bad\u{1b}\\",
            "\u{1b}_Gi=32,e=T,U=1;OK\u{1b}\\",
            "\u{1b}P>|ghostty 1.2.3\u{1b}\\", "\u{1b}]11;rgb:1e1e/1e1e/2e2e\u{1b}\\", "\u{1b}]10;rgb:ff/ff/ff\u{7}",
            "\u{1b}]11;#fdf6e3\u{1b}\\", "\u{1b}[?62;4;22c")
        let expected: [Reply] = [
            .mode(2026, setting: 2), .keyboardFlags(1), .graphics(keys: ["i": "31"], ok: true),
            .graphics(keys: ["i": "31"], ok: false), .graphics(keys: ["i": "32", "e": "T", "U": "1"], ok: true),
            .version("ghostty 1.2.3"),
            .color(slot: 11, .rgb(30, 30, 46)), .color(slot: 10, .rgb(255, 255, 255)),
            .color(slot: 11, .rgb(0xfd, 0xf6, 0xe3)), .deviceAttributes([62, 4, 22]),
        ]
        #expect(replies == expected.map(Input.reply))
    }

    @Test func aRepliesAmongKeysLeavesTheKeys() {
        let expected: [Input] = [.event(.key(Key("a"))), .reply(.mode(2026, setting: 2)), .event(.key(Key("b")))]
        #expect(decode("a\u{1b}[?2026;2$yb") == expected)
    }
}
