import Observation
import Testing
import Starling
import StarlingTesting

@MainActor
@Observable
private final class Mentioning {
    var isOpen = true
    var picked: [String] = []
}

@MainActor
@Suite struct LayoutTests {
    @Test func stacksShareSpaceAndSpacersTakeWhatsLeft() {
        let host = TestHost(size: Size(columns: 20, rows: 3)) {
            VStack(alignment: .leading) {
                HStack(spacing: 1) { Text("name"); Spacer(); Text("2m") }
                HStack { Spacer(); Text("right") }
                HStack(spacing: 1) { Text("a"); Text("b") }
            }
        }
        #expect(host.screen == """
            name              2m
                           right
            a b
            """)
    }

    @Test func paddingFramesAndAlignment() {
        let host = TestHost(size: Size(columns: 12, rows: 4)) {
            VStack(alignment: .leading) {
                Text("pad").padding(.leading, 2)
                Text("mid").frame(width: 9)
                Text("end").frame(maxWidth: .infinity, alignment: .trailing)
                Text("x").frame(width: 3, alignment: .trailing)
            }
        }
        #expect(host.screen == """
              pad
               mid
                     end
              x
            """)
    }

    @Test func layoutPriorityDecidesWhoKeepsTheirWidth() {
        let host = TestHost(size: Size(columns: 16, rows: 1)) {
            HStack(spacing: 1) {
                Text("a long channel name").lineLimit(1)
                Text("Yesterday").layoutPriority(1)
            }
        }
        #expect(host.screen == "a lon… Yesterday")
    }

    @Test func backgroundsFillAndOverlaysSitOnTop() {
        let wash = Color.rgb(40, 40, 50)
        let host = TestHost(size: Size(columns: 10, rows: 2)) {
            VStack(alignment: .leading) {
                Text("row").frame(maxWidth: .infinity, alignment: .leading).background(wash)
                Text("····").overlay(alignment: .trailing) { Text("!") }
            }
        }
        #expect(host.screen == "row\n···!")
        #expect(host.terminal.style(at: Point(column: 8, row: 0)).background == wash)
        #expect(host.terminal.style(at: Point(column: 8, row: 1)).background == .default)
    }

    @Test func aPopoverFloatsOverWhatsAboveItsAnchorAndFlipsBelowWhenThereIsNoRoom() {
        let mentioning = Mentioning()
        func menu() -> some View {
            VStack(alignment: .leading) {
                Text("Ada").onTapGesture { mentioning.picked.append("Ada") }
                Text("Iris").onTapGesture { mentioning.picked.append("Iris") }
            }
            .background(.rgb(40, 40, 48))
            .padding(.leading, 2)
        }
        let host = TestHost(size: Size(columns: 12, rows: 4)) {
            VStack(alignment: .leading) {
                Text("transcript")
                Text("more")
                Spacer()
                Text("> @").popover(isPresented: mentioning.isOpen) { menu() }
            }
        }
        // It covers what's above the field, from the field's leading edge and the panel's padding, and only where
        // it draws.
        #expect(host.screen == "transcript\nmoAda\n  Iris\n> @")
        // It takes clicks before what it covers.
        host.click(at: Point(column: 3, row: 2))
        #expect(mentioning.picked == ["Iris"])
        // Closing it shows what it covered.
        mentioning.isOpen = false
        #expect(host.screen == "transcript\nmore\n\n> @")

        // A field at the top has no room above, so its menu goes below.
        let top = TestHost(size: Size(columns: 12, rows: 4)) {
            VStack(alignment: .leading) {
                Text("> @").popover(isPresented: true) { menu() }
                Text("transcript")
            }
        }
        #expect(top.screen == "> @\ntrAda ript\n  Iris")
    }

    @Test func dividersFollowTheirStack() {
        let host = TestHost(size: Size(columns: 7, rows: 3)) {
            HStack {
                Text("ab")
                Divider()
                VStack { Text("cd"); Divider(); Text("ef") }
            }
        }
        // A divider takes all the length it's offered, as SwiftUI's does, so the column widens to the stack's edge.
        #expect(host.screen == "  │ cd\nab│────\n  │ ef")
    }
}
