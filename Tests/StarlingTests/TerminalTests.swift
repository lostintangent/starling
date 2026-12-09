import Observation
import Testing
@testable import Starling
import StarlingTesting

@MainActor
@Observable
private final class Channel {
    var name = "Launch site"
    var needsYou = 0
    var isWorking = false
    var showsReader = false
}

@MainActor
/// What the app tells the terminal besides its cells: its title, its progress and the clipboard, and handing it to
/// another program.
@Suite struct TerminalTests {
    @Test func theNewestViewsTitleShowsAndTheTerminalsOwnComesBackWhenItGoes() {
        let channel = Channel()
        let host = TestHost(size: Size(columns: 20, rows: 2),
                            capabilities: Capabilities(progressReports: true, colorDepth: .truecolor)) {
            VStack {
                if channel.showsReader { Text("reader").terminalTitle("Launch copy") }
                Text("transcript")
                    .terminalTitle(channel.needsYou > 0 ? "? \(channel.needsYou) · \(channel.name)" : channel.name)
                    .terminalProgress(channel.isWorking)
            }
        }
        #expect(host.screen.contains("transcript") && host.terminal.title == "Launch site")
        channel.needsYou = 2
        channel.isWorking = true
        host.update()
        #expect(host.terminal.title == "? 2 · Launch site" && host.terminal.showsProgress)
        // A name from a server can't end the title early or write anything else.
        channel.name = "Evil\u{1b}\\\u{7}\u{1b}[2J"
        host.update()
        #expect(host.terminal.title == "? 2 · Evil\\[2J")
        channel.showsReader = true
        host.update()
        #expect(host.terminal.title == "Launch copy")
        channel.showsReader = false
        host.update()
        #expect(host.terminal.title == "? 2 · Evil\\[2J")
        channel.isWorking = false
        host.update()
        #expect(!host.terminal.showsProgress)
    }

    @Test func progressGoesOnlyToTerminalsThatShowIt() {
        let host = TestHost(size: Size(columns: 10, rows: 1)) { Text("hi").terminalProgress(true) }
        #expect(host.screen == "hi" && !host.terminal.showsProgress)
        #expect(!Capabilities(replies: [], environment: ["TERM_PROGRAM": "iTerm.app", "TERM_PROGRAM_VERSION": "3.5.4"])
            .progressReports)
        #expect(Capabilities(replies: [], environment: ["TERM_PROGRAM": "iTerm.app", "TERM_PROGRAM_VERSION": "3.7.9"])
            .progressReports)
    }

    @Test func copyingOverSSHSendsOSC52() {
        #expect(String(decoding: Clipboard.sequence(for: "hi ✓"), as: UTF8.self) == "\u{1b}]52;c;aGkg4pyT\u{1b}\\")
        var written: [UInt8] = []
        Clipboard.copy("hi ✓", environment: ["SSH_CONNECTION": "10.0.0.2 22 10.0.0.1 22"]) { written += $0 }
        #expect(written == Clipboard.sequence(for: "hi ✓"))
        let host = TestHost(size: Size(columns: 10, rows: 1)) {
            CopyButton()
        }
        host.press(Key("c"))
        #expect(host.copied == ["Ship B"])
    }

    @Test(.timeLimit(.minutes(1))) func aProgramTheTerminalIsHandedToRunsThenEveryViewDrawsAgain() async {
        let channel = Channel()
        let host = TestHost(size: Size(columns: 20, rows: 1)) { Editing(channel: channel) }
        host.runProgram = { arguments in
            channel.name = "edited by \(arguments[0])"
            return 0
        }
        let frames = host.frames
        host.press(Key("g", .control))
        while !channel.isWorking { await Task.yield() }
        #expect(host.programs == [["vi", "draft.md"]])
        #expect(host.screen == "edited by vi" && host.frames > frames)
    }

    @Test func aCommandBesideTheTerminalReadsItsInputAndAnswersWithALine() {
        #expect(Subprocess.run(["cat"], input: Array("first\nsecond\n".utf8)) == "first")
        #expect(Subprocess.run(["no-such-command-\(UInt32.random(in: 0...UInt32.max))"]) == nil)
    }
}

private struct CopyButton: View {
    @Environment(\.copy) var copy
    var body: some View {
        Text("copy").onKeyPress { _ in
            copy("Ship B")
            return .handled
        }
    }
}

private struct Editing: View {
    let channel: Channel
    @Environment(\.runInTerminal) var runInTerminal
    var body: some View {
        Text(channel.name).onKeyPress { _ in
            Task {
                _ = await runInTerminal(["vi", "draft.md"])
                channel.isWorking = true
            }
            return .handled
        }
    }
}
