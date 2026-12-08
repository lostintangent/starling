import Testing
import Starling
import StarlingTesting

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
