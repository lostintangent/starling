import Foundation
import Observation
import Testing
@testable import Starling
import StarlingTesting
import Synchronization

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
        #expect(host.terminal.title == "? 2 · Evil \\ [2J")
        channel.showsReader = true
        host.update()
        #expect(host.terminal.title == "Launch copy")
        channel.showsReader = false
        host.update()
        #expect(host.terminal.title == "? 2 · Evil \\ [2J")
        // Nor can it break the title's line, or turn its words around.
        channel.name = "Trip to\nLisbon\u{202e}"
        host.update()
        #expect(host.terminal.title == "? 2 · Trip to Lisbon")
        channel.isWorking = false
        host.update()
        #expect(!host.terminal.showsProgress)
    }

    @Test func aNotificationPostsOnceWhenItAppearsWhileTheTerminalIsUnfocused() {
        for notifications in [NotificationProtocol.osc9, .osc99, .osc777] {
            let channel = Channel()
            let host = TestHost(size: Size(columns: 20, rows: 1),
                                capabilities: Capabilities(notifications: notifications, colorDepth: .truecolor)) {
                if channel.needsYou > 0 {
                    Text("request").terminalNotification(id: "request \(channel.needsYou)", title: channel.name,
                                                         body: "Lead needs your reply;\u{7}\u{1b}]2;pwned")
                }
            }
            // One that appears while you're looking never posts, even once you look away.
            channel.needsYou = 1
            host.update()
            host.setFocused(false)
            #expect(host.terminal.notifications.isEmpty)
            // One that appears while you're away posts once, cleaned of anything a terminal would act on.
            channel.needsYou = 2
            host.update()
            channel.name = "Launch; site"
            host.update()
            #expect(host.terminal.notifications.count == 1)
            let posted = host.terminal.notifications.first
            switch notifications {
            case .osc9: #expect(posted?.body == "Launch site: Lead needs your reply; ]2;pwned")
            case .osc99, .osc777: #expect(posted?.title == "Launch site" && posted?.body == "Lead needs your reply; ]2;pwned")
            }
        }
    }

    @Test func progressGoesOnlyToTerminalsThatShowIt() {
        let host = TestHost(size: Size(columns: 10, rows: 1)) { Text("hi").terminalProgress(true) }
        #expect(host.screen == "hi" && !host.terminal.showsProgress)
    }

    @Test func aPersonsInputRaisesTheLoopsPriorityUntilHalfASecondAfterTheLast() {
        var priority = InputPriority()
        let resting = qos_class_self()
        priority.wake(at: .zero, withInput: true)
        #expect(priority.isRaised && qos_class_self() == QOS_CLASS_USER_INTERACTIVE)
        // The frames that follow keep it, as a spring settles.
        priority.wake(at: .milliseconds(400), withInput: false)
        #expect(priority.isRaised)
        // Motion that runs alone, once the input stops, goes back to the thread's own.
        priority.wake(at: .milliseconds(600), withInput: false)
        #expect(!priority.isRaised && qos_class_self() == resting)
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

    @Test(arguments: [false, true]) func anAppQuitsLeavingOrKeepingItsScreen(keepsScreen: Bool) {
        let host = TestHost(size: Size(columns: 10, rows: 1)) { Quitting(keepsScreen: keepsScreen) }
        #expect(!host.didQuit)
        host.press(Key("q"))
        #expect(host.didQuit && host.didKeepScreen == keepsScreen)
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

    @Test(.timeLimit(.minutes(1)), arguments: [SIGTERM, SIGHUP])
    func sigtermAndSighupEndTheRun(signal: Int32) async throws {
        let fixture = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appending(path: "StarlingFixture").path
        // The run ends and gives the app back its terminal, so it exits on its own.
        let app = try PseudoTerminal(fixture)
        try await app.wait(for: "ready")
        #expect(try await app.quit(with: signal) == 0)
    }

    @Test(.timeLimit(.minutes(1))) func anAppStuckOnItsMainActorEndsOnceItsGraceIsUp() async throws {
        let fixture = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appending(path: "StarlingFixture").path
        // An app whose main actor never gets there ends as the signal would have ended it.
        let stuck = try PseudoTerminal(fixture, environment: ["STARLING_FIXTURE_STICKS": "1"])
        try await stuck.wait(for: "ready")
        let started = ContinuousClock.now
        #expect(try await stuck.quit(with: SIGTERM) == 128 + SIGTERM)
        #expect(started.duration(to: .now) >= .milliseconds(90))
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["exec", "fail"])
    func anAppThatKeepsItsScreenHandsItToTheNextWhichTakesItOver(restart: String) async throws {
        let fixture = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appending(path: "StarlingFixture").path
        // It execs itself, or the exec fails and it runs again in its own place.
        let app = try PseudoTerminal(fixture, environment: ["STARLING_FIXTURE_RESTARTS": restart])
        let entries = Mutex((count: 0, isOn: false))
        try await app.wait(for: "the restarted app") { screen in
            entries.withLock { $0 = (screen.alternateScreenEntries, screen.isOnAlternateScreen) }
            return screen.screen.contains("restarted")
        }
        // The first entered the alternate screen, and the one it became drew there without leaving it or entering it
        // again, so the shell never showed between them.
        #expect(entries.withLock { $0.count == 1 && $0.isOn })
        #expect(try await app.quit() == 0)
    }

    @Test func aCommandBesideTheTerminalReadsItsInputAndAnswersWithALine() {
        #expect(Subprocess.run(["cat"], input: Array("first\nsecond\n".utf8)) == "first")
        #expect(Subprocess.run(["no-such-command-\(UInt32.random(in: 0...UInt32.max))"]) == nil)
    }
}

/// A class of the tests' own, whose bundle sits beside the fixture app.
private final class Marker {}

private struct CopyButton: View {
    var body: some View {
        Text("copy").onKeyPress { _ in
            Clipboard.copy("Ship B")
            return .handled
        }
    }
}

private struct Quitting: View {
    let keepsScreen: Bool
    @Environment(\.quit) var quit
    @Environment(\.quitKeepingScreen) var quitKeepingScreen
    var body: some View {
        Text("q quits").onKeyPress(Key("q")) {
            keepsScreen ? quitKeepingScreen() : quit()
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
