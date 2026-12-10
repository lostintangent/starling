import Foundation
import Starling

/// A Starling app for the tests that need one in a terminal of its own. It shows "ready", and with
/// `STARLING_FIXTURE_STICKS` set, its main actor then spins for good, as a stuck app's would. With
/// `STARLING_FIXTURE_RESTARTS` set, it shows "restarting", ends keeping its screen and execs itself, and the next
/// shows "restarted". Once its run ends, it says so.
struct Fixture: App {
    static let environment = ProcessInfo.processInfo.environment
    static let isRestarted = CommandLine.arguments.contains("restarted")

    var body: some View { Ready() }
}

struct Ready: View {
    @Environment(\.quitKeepingScreen) var quitKeepingScreen

    var body: some View {
        Text(Fixture.isRestarted ? "restarted" : Fixture.environment["STARLING_FIXTURE_RESTARTS"] != nil ? "restarting" : "ready")
            .task { @MainActor in
                if Fixture.environment["STARLING_FIXTURE_STICKS"] != nil { while true {} }
                if Fixture.environment["STARLING_FIXTURE_RESTARTS"] != nil, !Fixture.isRestarted { quitKeepingScreen() }
            }
    }
}

try await Fixture.run { Fixture() }
if Fixture.environment["STARLING_FIXTURE_RESTARTS"] != nil, !Fixture.isRestarted {
    let path = CommandLine.arguments[0]
    let argv = [strdup(path), strdup("restarted"), nil]
    execv(path, argv)
}
print("ended")
