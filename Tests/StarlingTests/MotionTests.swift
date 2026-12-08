import Observation
import Testing
import Starling
import StarlingTesting

@MainActor
@Observable
private final class Panel {
    var isOpen = false
}

@MainActor
@Suite struct MotionTests {
    @Test func spinnersStepTogetherAndNothingWaitsWithoutThem() {
        let host = TestHost(size: Size(columns: 5, rows: 1)) {
            HStack(spacing: 1) { ProgressView(); ProgressView() }
        }
        #expect(host.screen == "⠋ ⠋")
        #expect(host.nextDeadline == .milliseconds(150))
        host.advance(by: .milliseconds(150))
        #expect(host.screen == "⠙ ⠙")
        host.advance(by: .milliseconds(1350))
        #expect(host.screen == "⠋ ⠋")
        let still = TestHost(size: Size(columns: 5, rows: 1)) { Text("rest") }
        #expect(still.nextDeadline == nil)
    }

    @Test func motionHoldsStillUnfocusedAndUnderReducedMotion() {
        let host = TestHost(size: Size(columns: 3, rows: 1)) { ProgressView() }
        host.setFocused(false)
        #expect(host.nextDeadline == nil)
        host.setFocused(true)
        #expect(host.nextDeadline != nil)
        let reduced = TestHost(size: Size(columns: 3, rows: 1), reduceMotion: true) { ProgressView() }
        #expect(reduced.screen == "⋯")
        #expect(reduced.nextDeadline == nil)
    }

    @Test func everyMinuteWakesOnceAMinuteOnTheWallClock() {
        var evaluations = 0
        let host = TestHost(size: Size(columns: 10, rows: 1), wallClock: 30) {
            TimelineView(.everyMinute) { _ in
                let _ = evaluations += 1
                Text("\(evaluations)")
            }
        }
        #expect(host.nextDeadline == .seconds(30))
        host.advance(by: .seconds(150))
        #expect(evaluations == 4)
    }

    @Test func aShimmerSweepsAHighlightAlongItsText() {
        let ink = Color.rgb(100, 100, 100), highlight = Color.rgb(250, 250, 250)
        let host = TestHost(size: Size(columns: 10, rows: 1)) {
            Text("working").foregroundStyle(ink).shimmer(highlight: highlight)
        }
        host.advance(by: .milliseconds(150))
        // Three steps in, the highlight's center is on the second character.
        #expect(host.terminal.style(at: Point(column: 1, row: 0)).foreground == highlight)
        #expect(host.terminal.style(at: Point(column: 5, row: 0)).foreground == ink)
        host.advance(by: .milliseconds(200))
        #expect(host.terminal.style(at: Point(column: 1, row: 0)).foreground == ink)
        #expect(host.terminal.style(at: Point(column: 5, row: 0)).foreground == highlight)
    }

    @Test func aDrawerSlidesInDimmingWhatsUnderIt() {
        let panel = Panel()
        let host = TestHost(size: Size(columns: 12, rows: 2), capabilities: Capabilities(
            colorDepth: .truecolor, foreground: .rgb(200, 200, 200), background: .rgb(0, 0, 0))) {
            Text("transcript").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .drawer(isPresented: panel.isOpen, width: 6, onDismiss: { panel.isOpen = false }) {
                    Text("list").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
        }
        #expect(host.screen == "transcript")
        panel.isOpen = true
        host.update()
        host.advance(by: .milliseconds(50))
        #expect(host.screen.hasPrefix("st"))
        host.advance(by: .milliseconds(200))
        #expect(host.screen == "list  ript")
        #expect(host.terminal.style(at: Point(column: 8, row: 0)).foreground == .rgb(90, 90, 90))
        host.click(at: Point(column: 9, row: 1))
        #expect(!panel.isOpen)
        host.advance(by: .milliseconds(200))
        #expect(host.screen == "transcript")
        #expect(host.nextDeadline == nil)
    }
}
