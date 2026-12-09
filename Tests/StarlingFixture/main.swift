import Foundation
import Starling

/// A Starling app for the tests that need one in a terminal of its own. It shows "ready", and with
/// `STARLING_FIXTURE_STICKS` set, its main actor then spins for good, as a stuck app's would. Once its run ends, it
/// says so.
struct Fixture: App {
    var body: some View {
        Text("ready").task { @MainActor in
            guard ProcessInfo.processInfo.environment["STARLING_FIXTURE_STICKS"] != nil else { return }
            while true {}
        }
    }
}

try await Fixture.run { Fixture() }
print("ended")
