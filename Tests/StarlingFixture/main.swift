import Foundation
import Starling

/// A Starling app for the tests that need one in a terminal of its own. It shows "ready", and with
/// `STARLING_FIXTURE_STICKS` set, its main actor then spins for good, as a stuck app's would. With
/// `STARLING_FIXTURE_RESTARTS` set, it shows "restarting", ends keeping its screen and execs itself, or, set to
/// "fail", execs what can't run and runs again in its own place. Either way the next shows "restarted". Once its run
/// ends, it says so. A signal gives it a tenth of a second to end, rather than a second.
let environment = ProcessInfo.processInfo.environment
endingGrace = .milliseconds(100)
let restarts = environment["STARLING_FIXTURE_RESTARTS"]
var isRestarted = CommandLine.arguments.contains("restarted")

struct Fixture: App {
    var body: some View { Ready() }
}

struct Ready: View {
    @Environment(\.quitKeepingScreen) var quitKeepingScreen

    var body: some View {
        Text(isRestarted ? "restarted" : restarts != nil ? "restarting" : "ready")
            .task { @MainActor in
                if environment["STARLING_FIXTURE_STICKS"] != nil { while true {} }
                if restarts != nil, !isRestarted { quitKeepingScreen() }
            }
    }
}

try await Fixture.run { Fixture() }
if let restarts, !isRestarted {
    let path = restarts == "fail" ? "/dev/null" : CommandLine.arguments[0]
    execv(path, [strdup(path), strdup("restarted"), nil])
    isRestarted = true
    try await Fixture.run { Fixture() }
}
print("ended")
