import Observation
import Testing
import Starling
import StarlingTesting

@MainActor
@Observable
private final class Roster {
    var names = ["Ada", "Iris", "Moss"]
    var status = "idle"
    var evaluations = 0
}

@MainActor
private struct StatusLine: View {
    let roster: Roster

    var body: some View {
        roster.evaluations += 1
        return Text("status: \(roster.status)")
    }
}

@MainActor
@Suite struct InvalidationTests {
    @Test func aChangeRedrawsOnlyTheViewsThatReadIt() {
        let roster = Roster()
        let host = TestHost(size: Size(columns: 30, rows: 5)) {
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

    @Test func nothingChangedWritesNothing() {
        let roster = Roster()
        let host = TestHost(size: Size(columns: 30, rows: 5)) { StatusLine(roster: roster) }
        _ = host.screen
        let before = host.terminal.bytesRead, evaluations = roster.evaluations
        host.update()
        #expect(host.terminal.bytesRead == before)
        #expect(roster.evaluations == evaluations)
    }

    @Test func rowsComeAndGoByTheirIDs() {
        let roster = Roster()
        let host = TestHost(size: Size(columns: 30, rows: 5)) {
            VStack(alignment: .leading) { ForEach(roster.names, id: \.self) { Text($0) } }
        }
        _ = host.screen
        roster.names = ["Iris", "Pixel", "Ada"]
        #expect(host.screen == "Iris\nPixel\nAda")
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
