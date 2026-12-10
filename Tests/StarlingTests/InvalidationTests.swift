import Foundation
import Observation
import Testing
@testable import Starling
import StarlingTesting

@MainActor
@Observable
private final class Resting {
    var cursor = "Ada"
    var rests: [String] = []
}

/// A cursor that's rested once it has stayed on a row half a second.
private struct RestingCursor: View {
    let resting: Resting
    @Environment(\.clock) private var clock

    var body: some View {
        Text(resting.rests.last == resting.cursor ? "\(resting.cursor) rested" : resting.cursor)
            .task(id: resting.cursor) {
                do { try await clock.sleep(for: .milliseconds(500)) } catch { return }
                resting.rests.append(resting.cursor)
            }
    }
}

@MainActor
@Observable
private final class Roster {
    var names = ["Ada", "Iris", "Moss"]
    var status = "idle"
    var evaluations = 0
    /// How many times a row was evaluated, which no view reads.
    @ObservationIgnored var rowEvaluations = 0
}

private struct NameRow: View, @MainActor Equatable {
    let name: String
    let roster: Roster

    var body: some View {
        roster.rowEvaluations += 1
        return Text(name)
    }

    static func == (lhs: NameRow, rhs: NameRow) -> Bool { lhs.name == rhs.name }
}

@MainActor
private struct StatusLine: View {
    let roster: Roster

    var body: some View {
        roster.evaluations += 1
        return Text("status: \(roster.status)")
    }
}

/// The first name, and the status under it, which is given a new value whenever the names change.
@MainActor
private struct Header: View {
    let roster: Roster

    var body: some View {
        VStack(alignment: .leading) {
            if let name = roster.names.first {
                Text(name)
                Status(roster: roster)
            }
        }
    }
}

/// The roster's status, which reads nothing else.
@MainActor
private struct Status: View {
    let roster: Roster

    var body: some View { Text("status: \(roster.status)") }
}

@MainActor
@Suite struct InvalidationTests {
    @Test func aBurstOfChangesDrawsAFewFramesAtOnceThenAtTheDisplaysPace() {
        let roster = Roster()
        let host = TestHost(size: Size(columns: 20, rows: 1)) {
            StatusLine(roster: roster).onKeyPress { _ in
                roster.status = "pressed"
                return .handled
            }
        }
        func shown() -> String { host.terminal.text(ofRow: 0).trimmingCharacters(in: .whitespaces) }
        host.advance(by: .milliseconds(100))
        #expect(host.frames == 1)
        // A few changes together draw at once, as a status change on two streams does.
        for count in 1...3 {
            roster.status = "\(count)"
            host.advance(by: .milliseconds(1))
        }
        #expect(host.frames == 4 && shown() == "status: 3")
        // Then a burst waits for the budget's next frame, however many changes it brings, and draws once with the last.
        let evaluations = roster.evaluations
        for count in 4...250 {
            roster.status = "\(count)"
            host.advance(by: .microseconds(20))
        }
        #expect(host.frames == 4 && shown() == "status: 3")
        host.advance(by: .milliseconds(5))
        #expect(host.frames == 5 && shown() == "status: 250")
        #expect(roster.evaluations == evaluations + 1)
        // A key right after that frame draws without waiting.
        host.press(Key("k"))
        #expect(host.frames == 6 && shown() == "status: pressed")
    }

    @Test func aChangeRightAfterAFrameOfMotionDrawsWithoutWaiting() {
        let roster = Roster()
        let host = TestHost(size: Size(columns: 20, rows: 1)) {
            HStack(spacing: 1) { ProgressView(); StatusLine(roster: roster) }
        }
        // The spinner's frame at 150 ms drew time alone, so it holds back nothing.
        host.advance(by: .milliseconds(151))
        let frames = host.frames
        roster.status = "working"
        host.advance(by: .zero)
        #expect(host.frames == frames + 1 && host.terminal.text(ofRow: 0).contains("working"))
    }

    @Test func aChangeRedrawsOnlyTheViewsThatReadIt() {
        let roster = Roster()
        let host = TestHost(size: Size(columns: 30, rows: 5), rendersBytes: true) {
            VStack(alignment: .leading) {
                StatusLine(roster: roster)
                ForEach(roster.names, id: \.self) { Text($0) }
            }
        }
        #expect(host.screen == "status: idle\nAda\nIris\nMoss")
        let before = host.terminal.bytesRead
        let evaluations = roster.evaluations
        roster.status = "working"
        #expect(host.screen == "status: working\nAda\nIris\nMoss")
        #expect(roster.evaluations == evaluations + 1)
        // Only the status line's cells were written, not the names below it.
        #expect(host.terminal.bytesRead - before < 40)
    }

    @Test func aStackTracksWhatItsForEachsRowsReadAsItMakesThem() {
        let roster = Roster()
        let host = TestHost(size: Size(columns: 20, rows: 3)) {
            VStack(alignment: .leading) {
                ForEach(0..<3, id: \.self) { Text(roster.names[$0]) }
            }
            .padding(.leading, 1)
        }
        #expect(host.screen == " Ada\n Iris\n Moss")
        roster.names[1] = "Ivy"
        #expect(host.screen == " Ada\n Ivy\n Moss")
    }

    @Test func aChangeHandlerRunsWithTheOldAndNewValuesOnceTheFrameIsDone() {
        let roster = Roster()
        var seen: [String] = []
        // An optional value, which is nil while idle, counts as seen too.
        let host = TestHost(size: Size(columns: 20, rows: 1)) {
            StatusLine(roster: roster).onChange(of: roster.status.hasPrefix("idle") ? nil : roster.status, initial: true) {
                seen.append("\($0 ?? "nil") → \($1 ?? "nil")")
            }
        }
        #expect(seen == ["nil → nil"])
        roster.status = "idle still"
        host.update()
        roster.status = "working"
        host.update()
        host.update()
        #expect(seen == ["nil → nil", "nil → working"])
    }

    @Test func aTaskStartsOnceItsViewsFirstFrameIsOutAndIsCancelledWhenTheViewGoes() async {
        let roster = Roster()
        var started = false
        let (events, record) = AsyncStream.makeStream(of: String.self)
        let host = TestHost(size: Size(columns: 20, rows: 1)) {
            if roster.status == "idle" {
                StatusLine(roster: roster).task {
                    started = true
                    record.yield("started")
                    try? await Task.sleep(for: .seconds(3600))
                    record.yield(Task.isCancelled ? "cancelled" : "finished")
                }
            }
        }
        #expect(host.screen == "status: idle" && !started)
        var next = events.makeAsyncIterator()
        #expect(await next.next() == "started")
        roster.status = "working"
        host.update()
        #expect(await next.next() == "cancelled")
    }

    @Test(.timeLimit(.minutes(1))) func aTaskIsCancelledWhenItsWholeTreeGoes() async {
        let (events, record) = AsyncStream.makeStream(of: String.self)
        var host: TestHost? = TestHost(size: Size(columns: 20, rows: 1)) {
            Text("waiting").task {
                record.yield("started")
                try? await Task.sleep(for: .seconds(3600))
                record.yield(Task.isCancelled ? "cancelled" : "finished")
            }
        }
        var next = events.makeAsyncIterator()
        #expect(await next.next() == "started")
        #expect(host?.screen == "waiting")
        host = nil
        #expect(await next.next() == "cancelled")
    }

    @Test(.timeLimit(.minutes(1))) func aTaskForAnIDSleepsOnTheTestsClockAndStartsAgainWhenTheIDChanges() async {
        let resting = Resting()
        let host = TestHost(size: Size(columns: 20, rows: 1)) { RestingCursor(resting: resting) }
        await host.wait(for: .milliseconds(499))
        #expect(host.screen == "Ada")
        // The cursor moves before the rest is up, so Ada's task is cancelled and Bo's waits a rest of its own.
        resting.cursor = "Bo"
        await host.wait(for: .milliseconds(1))
        #expect(host.screen == "Bo")
        await host.wait(for: .milliseconds(498))
        #expect(host.screen == "Bo")
        await host.wait(for: .milliseconds(1))
        #expect(host.screen == "Bo rested")
        #expect(resting.rests == ["Bo"])
    }

    @Test(.timeLimit(.minutes(1))) func aNewIDGivesAViewAFreshNodeAndTheOldOneGoes() async {
        let roster = Roster()
        let (events, record) = AsyncStream.makeStream(of: String.self)
        let host = TestHost(size: Size(columns: 20, rows: 1)) {
            let name = roster.names[0]
            Text("\(name) \(roster.status)").task {
                record.yield("\(name) started")
                try? await Task.sleep(for: .seconds(3600))
                record.yield("\(name) \(Task.isCancelled ? "cancelled" : "finished")")
            }
            .id(name)
        }
        #expect(host.screen == "Ada idle")
        var next = events.makeAsyncIterator()
        #expect(await next.next() == "Ada started")
        // The same id keeps its node, so its task carries on.
        roster.status = "working"
        #expect(host.screen == "Ada working")
        roster.names[0] = "Iris"
        #expect(host.screen == "Iris working")
        let first = await next.next(), second = await next.next()
        #expect([first, second].compactMap(\.self).sorted() == ["Ada cancelled", "Iris started"])
    }

    @Test func aNodeEvaluatedForANewValueOrGoneEndsItsLastTracking() {
        let roster = Roster()
        let tree = ViewTree(size: Size(columns: 20, rows: 2), environment: EnvironmentValues(), content: Header(roster: roster))
        tree.update()
        for index in 0..<50 {
            roster.names[0] = "Ada \(index)"
            tree.update()
        }
        // Only the status line's latest evaluation still hears the status.
        roster.status = "working"
        #expect(tree.invalidations.count == 1)
        tree.update()
        #expect(tree.buffer.text(ofRow: 1).hasPrefix("status: working"))
        roster.names = []
        tree.update()
        roster.status = "idle"
        #expect(tree.invalidations.count == 0)
    }

    @Test func nothingChangedWritesNothing() {
        let roster = Roster()
        let host = TestHost(size: Size(columns: 30, rows: 5),
                            capabilities: Capabilities(synchronizedOutput: true, colorDepth: .truecolor),
                            rendersBytes: true) {
            StatusLine(roster: roster)
        }
        _ = host.screen
        let before = host.terminal.bytesRead, evaluations = roster.evaluations
        host.update()
        #expect(host.terminal.bytesRead == before)
        #expect(roster.evaluations == evaluations)
    }

    @Test func rowsKeepTheirViewsByIDAsTheyMove() {
        let roster = Roster()
        let host = TestHost(size: Size(columns: 30, rows: 5)) {
            VStack(alignment: .leading) { ForEach(roster.names, id: \.self) { NameRow(name: $0, roster: roster) } }
        }
        #expect(host.screen == "Ada\nIris\nMoss")
        let evaluations = roster.rowEvaluations
        // Each row moves with its name, so only the new one is evaluated.
        roster.names = ["Pixel", "Moss", "Ada", "Iris"]
        #expect(host.screen == "Pixel\nMoss\nAda\nIris")
        #expect(roster.rowEvaluations == evaluations + 1)
        roster.names = []
        #expect(host.screen == "")
    }

    @Test func aViewReadsTheEnvironment() {
        struct Scheme: View {
            @Environment(\.colorScheme) var scheme
            var body: some View { Text(scheme == .dark ? "dark" : "light") }
        }
        let host = TestHost(size: Size(columns: 10, rows: 1), colorScheme: .dark) { Scheme() }
        #expect(host.screen == "dark")
        host.setColorScheme(.light)
        #expect(host.screen == "light")
    }
}
