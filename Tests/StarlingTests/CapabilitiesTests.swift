import Testing
@testable import Starling

/// Each terminal's answers to the probe, with its environment. Ghostty's, iTerm2's, Terminal.app's and tmux's were
/// captured on macOS 27, tmux running inside Terminal.app, and VS Code's are xterm.js 6.0's, which its terminal runs.
/// kitty's and WezTerm's are read from their sources at kitty 0.51.1 and WezTerm's main branch, in their default
/// configurations.
@Suite struct CapabilitiesTests {
    private func capabilities(_ replies: String, _ environment: [String: String]) -> Capabilities {
        var decoder = InputDecoder()
        var inputs: [Input] = []
        decoder.decode(Array(replies.utf8), into: &inputs)
        var answers: [Reply] = []
        var scheme: ColorScheme?
        for input in inputs {
            switch input {
            case .reply(let reply): answers.append(reply)
            case .event(.colorScheme(let reported)): scheme = reported
            case .event: Issue.record("The probe's replies held an event: \(input)")
            }
        }
        #expect(answers.last.map { if case .deviceAttributes = $0 { true } else { false } } == true)
        return Capabilities(replies: answers, colorScheme: scheme, environment: environment)
    }

    @Test func terminalApp() {
        let found = capabilities(
            "\u{1b}]10;rgb:ffff/ffff/ffff\u{7}\u{1b}]11;rgb:1e1e/1e1e/1e1e\u{7}\u{1b}[?1;2c",
            ["TERM": "xterm-256color", "TERM_PROGRAM": "Apple_Terminal", "TERM_PROGRAM_VERSION": "488.9",
             "COLORTERM": "truecolor"])
        #expect(found == Capabilities(
            colorDepth: .truecolor, name: "Apple_Terminal 488.9", foreground: .rgb(255, 255, 255),
            background: .rgb(30, 30, 30), colorScheme: .dark))
    }

    @Test func tmux() {
        let found = capabilities(
            "\u{1b}[?2026;2$y\u{1b}[?2031;2$y\u{1b}[?2048;0$y\u{1b}P>|tmux 3.8\u{1b}\\"
                + "\u{1b}]10;rgb:ffff/ffff/ffff\u{1b}\\\u{1b}]11;rgb:1e1e/1e1e/1e1e\u{1b}\\\u{1b}[?997;1n\u{1b}[?1;2;4c",
            ["TERM": "screen-256color", "TERM_PROGRAM": "tmux", "TERM_PROGRAM_VERSION": "3.8", "COLORTERM": "truecolor",
             "TMUX": "/private/tmp/tmux-501/default,42560,0"])
        #expect(found == Capabilities(
            synchronizedOutput: true, colorSchemeReports: true, colorDepth: .truecolor, name: "tmux 3.8",
            foreground: .rgb(255, 255, 255), background: .rgb(30, 30, 30), colorScheme: .dark))
    }

    @Test func vsCode() {
        let found = capabilities(
            "\u{1b}[?2026;2$y\u{1b}[?2031;0$y\u{1b}[?2048;0$y\u{1b}[?1;2c",
            ["TERM": "xterm-256color", "TERM_PROGRAM": "vscode", "TERM_PROGRAM_VERSION": "1.107.0",
             "COLORTERM": "truecolor"])
        // Its images are off, which leaves sixel out of its DA1.
        #expect(found == Capabilities(synchronizedOutput: true, colorDepth: .truecolor, name: "vscode 1.107.0"))
    }

    @Test func ghostty() {
        // Ghostty reports the Mac's light appearance while its own theme is dark, and its background decides. It
        // doesn't know the feature query, and draws placeholders.
        let found = capabilities(
            "\u{1b}[?69;2$y\u{1b}[?2026;2$y\u{1b}[?2031;2$y\u{1b}[?2048;2$y\u{1b}[?0u\u{1b}_Gi=31;OK\u{1b}\\"
                + "\u{1b}_Gi=32;EINVAL: dimensions required\u{1b}\\\u{1b}P>|ghostty 1.4.0\u{1b}\\\u{1b}]10;rgb:ffff/ffff/ffff\u{1b}\\\u{1b}]11;rgb:2828/2c2c/3434\u{1b}\\"
                + "\u{1b}[?997;2n\u{1b}[6;34;16t\u{1b}[?62;22;52c",
            ["TERM": "xterm-ghostty", "TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.4.0", "COLORTERM": "truecolor"])
        #expect(found == Capabilities(
            synchronizedOutput: true, colorSchemeReports: true, inBandResize: true,
            leftRightMargins: true, kittyKeyboard: true, kittyGraphics: true, progressReports: true,
            notifications: .osc777, colorDepth: .truecolor, name: "ghostty 1.4.0",
            foreground: .rgb(255, 255, 255), background: .rgb(40, 44, 52), colorScheme: .dark,
            cellPixels: Size(columns: 16, rows: 34)))
    }

    @Test func kitty() {
        let found = capabilities(
            "\u{1b}[?2026;2$y\u{1b}[?2031;2$y\u{1b}[?2048;2$y\u{1b}[?0u\u{1b}_Gi=31;OK\u{1b}\\"
                + "\u{1b}_Gi=32,e=T,U=1;OK\u{1b}\\\u{1b}P>|kitty(0.51.1)\u{1b}\\\u{1b}]10;rgb:dddd/dddd/dddd\u{1b}\\\u{1b}]11;rgb:0000/0000/0000\u{1b}\\"
                + "\u{1b}[?997;1n\u{1b}[?62;52;c",
            ["TERM": "xterm-kitty", "COLORTERM": "truecolor"])
        #expect(found == Capabilities(
            synchronizedOutput: true, colorSchemeReports: true, inBandResize: true, kittyKeyboard: true,
            kittyGraphics: true, notifications: .osc99, colorDepth: .truecolor, name: "kitty(0.51.1)", foreground: .rgb(221, 221, 221),
            background: .rgb(0, 0, 0), colorScheme: .dark))
    }

    @Test func iTerm2() {
        // iTerm2 calls modes it doesn't know permanently reset. Before 3.7.10 it accepts a placeholder's image
        // without drawing it, and doesn't know the feature query that would say so.
        let found = capabilities(
            "\u{1b}[?2026;2$y\u{1b}[?2031;2$y\u{1b}[?2048;2$y\u{1b}[?0u\u{1b}_Gi=31;OK\u{1b}\\"
                + "\u{1b}_Gi=32;invalid payload\u{1b}\\\u{1b}P>|iTerm2 3.7.9\u{1b}\\\u{1b}]10;rgb:dcaa/dcab/dcaa\u{1b}\\\u{1b}]11;rgb:158e/193a/1e75\u{1b}\\"
                + "\u{1b}[?997;1n\u{1b}[6;17;7t\u{1b}[?64;1;2;4;6;17;18;21;22;52c",
            ["TERM": "xterm-256color", "TERM_PROGRAM": "iTerm.app", "TERM_PROGRAM_VERSION": "3.7.9",
             "COLORTERM": "truecolor"])
        #expect(found == Capabilities(
            synchronizedOutput: true, colorSchemeReports: true, inBandResize: true, kittyKeyboard: true,
            inlineImages: true, progressReports: true, notifications: .osc9, colorDepth: .truecolor,
            name: "iTerm2 3.7.9",
            foreground: .rgb(220, 220, 220), background: .rgb(21, 25, 30), colorScheme: .dark,
            cellPixels: Size(columns: 7, rows: 17)))
        // Before 3.7, iTerm2 reads OSC 9;4 as a notification to post.
        let older = capabilities("\u{1b}[?62c", ["TERM_PROGRAM": "iTerm.app", "TERM_PROGRAM_VERSION": "3.5.4"])
        #expect(!older.progressReports && older.notifications == .osc9)
    }

    @Test func wezTerm() {
        // WezTerm answers the kitty keyboard query only when its config turns the protocol on. It takes the feature
        // query for a plain one, and has no placeholders.
        let found = capabilities(
            "\u{1b}[?2026;2$y\u{1b}[?2031;0$y\u{1b}[?2048;0$y\u{1b}_Gi=31;OK\u{1b}\\"
                + "\u{1b}_Gi=32;OK\u{1b}\\\u{1b}P>|WezTerm 20240203-110809-5046fc22\u{1b}\\\u{1b}]10;rgb:b2b2/b2b2/b2b2\u{1b}\\"
                + "\u{1b}]11;rgb:0000/0000/0000\u{1b}\\\u{1b}[?65;4;6;18;22;52c",
            ["TERM": "xterm-256color", "TERM_PROGRAM": "WezTerm", "TERM_PROGRAM_VERSION": "20240203-110809-5046fc22"])
        #expect(found == Capabilities(
            synchronizedOutput: true, inlineImages: true, notifications: .osc777,
            colorDepth: .truecolor, name: "WezTerm 20240203-110809-5046fc22", foreground: .rgb(178, 178, 178),
            background: .rgb(0, 0, 0), colorScheme: .dark))
    }

    @Test func thrush() {
        // Thrush, in Mutation and Toy Box's own terminals, names itself only through XTVERSION, with no version, as
        // its main branch answers. It shows progress and posts notifications, and answers no graphics query yet.
        let found = capabilities("\u{1b}[?2026;2$y\u{1b}P>|Thrush\u{1b}\\\u{1b}[?62;22c", ["TERM": "xterm-256color"])
        #expect(found == Capabilities(synchronizedOutput: true, progressReports: true, notifications: .osc777,
                                      colorDepth: .palette, name: "Thrush"))
    }

    @Test func aFeatureReplyDecidesWhetherATerminalDrawsPlaceholders() {
        func placeholders(_ reply: String, name: String, graphics: String = "OK") -> Bool {
            capabilities("\u{1b}_Gi=31;\(graphics)\u{1b}\\\u{1b}_Gi=32,\(reply);OK\u{1b}\\\u{1b}P>|\(name)\u{1b}\\\u{1b}[?62c", [:])
                .kittyGraphics
        }
        #expect(placeholders("e=T,U=1", name: "iTerm2 3.7.10"))
        #expect(!placeholders("e=T", name: "ghostty 1.5.0"))
        // Whatever the graphics query's answer.
        #expect(placeholders("e=T,U=1", name: "Mutation 1.0", graphics: "EINVAL:unsupported format"))
    }

    @Test func insideTmuxTheTerminalTmuxDrawsForDecidesWhetherImagesDraw() {
        let tmux = capabilities(
            "\u{1b}[?2026;2$y\u{1b}P>|tmux 3.8\u{1b}\\\u{1b}[?1;2;4c",
            ["TERM": "tmux-256color", "TERM_PROGRAM": "tmux", "TMUX": "/private/tmp/tmux-501/default,42560,0"])
        #expect(!tmux.kittyGraphics)
        // tmux's answer in Ghostty, as captured, with each allow-passthrough.
        let ghostty = "ghostty 1.4.0\t256,bpaste,ccolour,clipboard,hyperlinks,cstyle,extkeys,focus,margins,mouse,osc7,"
            + "overline,progressbar,RGB,strikethrough,sync,title,usstyle\t"
        #expect(tmux.attached(to: TmuxClient(answer: ghostty + "all")).kittyGraphics)
        // With passthrough only while the pane shows, an image sent while it's hidden would be lost.
        #expect(!tmux.attached(to: TmuxClient(answer: ghostty + "on")).kittyGraphics)
        // A client on a terminal without placeholders, such as one on a phone, gets none.
        #expect(!tmux.attached(to: TmuxClient(answer: "Blink 17.3\t256,RGB\tall")).kittyGraphics)
        #expect(TmuxClient(answer: "\t\toff") == nil)
    }

    @Test func aTerminalThatAnswersOnlyDA1GetsTheLeast() {
        let found = capabilities("\u{1b}[?62c", ["TERM": "xterm"])
        #expect(found == Capabilities(colorDepth: .ansi))
    }

    @Test func noColorTurnsColorOff() {
        let found = capabilities("\u{1b}[?62c", ["TERM": "xterm-256color", "COLORTERM": "truecolor", "NO_COLOR": "1"])
        #expect(found.colorDepth == .none)
    }

    @Test func aLightBackgroundMakesALightScheme() {
        let found = capabilities("\u{1b}]11;rgb:fdfd/f6f6/e3e3\u{1b}\\\u{1b}[?62c", [:])
        #expect(found.colorScheme == .light)
    }
}
