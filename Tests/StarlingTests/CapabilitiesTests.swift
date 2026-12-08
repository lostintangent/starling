import Testing
@testable import Starling

/// Each terminal's answers to the probe, as it sent them, with its environment. Terminal.app's and tmux's were
/// captured on macOS 27, tmux running inside Terminal.app. VS Code's are xterm.js 6.0's, which its terminal runs.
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
            "\u{1b}[?2026;2$y\u{1b}[?2027;0$y\u{1b}[?2031;2$y\u{1b}[?2048;0$y\u{1b}P>|tmux 3.8\u{1b}\\"
                + "\u{1b}]10;rgb:ffff/ffff/ffff\u{1b}\\\u{1b}]11;rgb:1e1e/1e1e/1e1e\u{1b}\\\u{1b}[?997;1n\u{1b}[?1;2;4c",
            ["TERM": "screen-256color", "TERM_PROGRAM": "tmux", "TERM_PROGRAM_VERSION": "3.8", "COLORTERM": "truecolor",
             "TMUX": "/private/tmp/tmux-501/default,42560,0"])
        #expect(found == Capabilities(
            synchronizedOutput: true, colorSchemeReports: true, sixel: true, colorDepth: .truecolor, name: "tmux 3.8",
            foreground: .rgb(255, 255, 255), background: .rgb(30, 30, 30), colorScheme: .dark))
    }

    @Test func vsCode() {
        let found = capabilities(
            "\u{1b}[?2026;2$y\u{1b}[?2027;0$y\u{1b}[?2031;0$y\u{1b}[?2048;0$y\u{1b}[?1;2c",
            ["TERM": "xterm-256color", "TERM_PROGRAM": "vscode", "TERM_PROGRAM_VERSION": "1.107.0",
             "COLORTERM": "truecolor"])
        #expect(found == Capabilities(
            synchronizedOutput: true, inlineImages: true, colorDepth: .truecolor, name: "vscode 1.107.0"))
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
