import Foundation
import Observation
import Testing
import Starling
import StarlingTesting

@MainActor
@Observable
private final class Panel {
    var isOpen = false
    var needsYou = 2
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

    @Test func explicitMomentsWakeOnceEachEvenUnderReducedMotion() {
        var evaluations = 0
        let began = Date(timeIntervalSince1970: 1000)
        let host = TestHost(size: Size(columns: 10, rows: 1), reduceMotion: true, wallClock: 1000) {
            TimelineView(.explicit([began + 1])) { context in
                let _ = evaluations += 1
                Text(context.date.timeIntervalSince(began) >= 1 ? "slow" : "quick")
            }
        }
        #expect(host.screen == "quick" && host.nextDeadline == .seconds(1))
        host.advance(by: .seconds(1))
        #expect(host.screen == "slow" && host.nextDeadline == nil)
        host.advance(by: .seconds(60))
        #expect(evaluations == 2)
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

    @Test func anArrivalFadesInFromTheBackgroundWithItsImagesInQuarters() {
        let image = TerminalImage(png: [], size: Size(columns: 1, rows: 1))
        var variants: [Double] = []
        let arrived = Date(timeIntervalSince1970: 1000)
        let host = TestHost(size: Size(columns: 4, rows: 1),
                            capabilities: Capabilities(kittyGraphics: true, colorDepth: .truecolor),
                            wallClock: 1000) {
            HStack {
                Image(image) { opacity in
                    variants.append(opacity)
                    return image
                }
                Text("new").foregroundStyle(.rgb(255, 255, 255))
            }
            .fadesIn(from: arrived)
        }
        func ink() -> Color { host.terminal.style(at: Point(column: 1, row: 0)).foreground }
        // It starts at the terminal's background, eases out and ends in its own colors.
        let start = ink()
        host.advance(by: .milliseconds(60))
        let early = ink()
        host.advance(by: .milliseconds(180))
        #expect(start != early && early != .rgb(255, 255, 255) && ink() == .rgb(255, 255, 255))
        #expect(host.nextDeadline == nil)
        #expect(Set(variants).isSubset(of: [0.25, 0.5, 0.75]) && variants.contains(0.25))
        // Something that arrived long ago appears whole, and so does everything under reduced motion.
        let old = TestHost(size: Size(columns: 4, rows: 1), wallClock: 2000) {
            Text("old").foregroundStyle(.rgb(255, 255, 255)).fadesIn(from: arrived)
        }
        let reduced = TestHost(size: Size(columns: 4, rows: 1), reduceMotion: true, wallClock: 1000) {
            Text("new").foregroundStyle(.rgb(255, 255, 255)).fadesIn(from: arrived)
        }
        for host in [old, reduced] {
            #expect(host.terminal.style(at: .zero).foreground == .rgb(255, 255, 255) && host.nextDeadline == nil)
        }
    }

    @Test func aCountTicksThroughTheNumbersBetweenThenFlashesFromInkToItsColor() {
        let panel = Panel()
        let amber = Color.rgb(250, 160, 0)
        func counting(reduceMotion: Bool) -> TestHost {
            TestHost(size: Size(columns: 4, rows: 1), reduceMotion: reduceMotion) {
                Count(panel.needsYou) { Text("? \($0)").foregroundStyle(amber) }
            }
        }
        let host = counting(reduceMotion: false)
        func shown() -> (String, Color) { (host.screen, host.terminal.style(at: Point(column: 2, row: 0)).foreground) }
        #expect(shown() == ("? 2", amber))
        panel.needsYou = 5
        host.advance(by: .zero)
        #expect(shown().0 == "? 3")
        host.advance(by: .milliseconds(40))
        #expect(shown().0 == "? 4")
        host.advance(by: .milliseconds(40))
        // It lands on the new count in the terminal's ink, then fades back to its own color.
        #expect(shown() == ("? 5", .rgb(242, 242, 242)))
        host.advance(by: .milliseconds(200))
        #expect(shown().1 != amber && shown().1 != .rgb(242, 242, 242))
        host.advance(by: .milliseconds(200))
        #expect(shown() == ("? 5", amber) && host.nextDeadline == nil)
        // With reduced motion it simply changes.
        panel.needsYou = 2
        let reduced = counting(reduceMotion: true)
        panel.needsYou = 9
        #expect(reduced.screen == "? 9" && reduced.terminal.style(at: Point(column: 2, row: 0)).foreground == amber)
    }

    @Test func aDrawerSlidesInDimmingWhatsUnderIt() {
        let panel = Panel()
        let host = TestHost(size: Size(columns: 12, rows: 2), foreground: .rgb(200, 200, 200), background: .rgb(0, 0, 0)) {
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

    @Test func whatsUnderAPanelDimsOver120Milliseconds() {
        let panel = Panel()
        let host = TestHost(size: Size(columns: 12, rows: 1), foreground: .rgb(200, 200, 200), background: .rgb(0, 0, 0)) {
            Text("transcript").dimmed(panel.isOpen)
        }
        func ink() -> Color { host.terminal.style(at: .zero).foreground }
        panel.isOpen = true
        host.update()
        host.advance(by: .milliseconds(40))
        #expect(ink() != .rgb(200, 200, 200) && ink() != .rgb(90, 90, 90))
        host.advance(by: .milliseconds(100))
        #expect(ink() == .rgb(90, 90, 90) && host.nextDeadline == nil)
    }

    /// An image under a drawer dims in one step as the drawer starts to slide, so the terminal gets one dimmed
    /// variant of it rather than one for every frame.
    @Test func anImageUnderADrawerDimsInOneStep() {
        let panel = Panel()
        let image = TerminalImage(png: [UInt8](repeating: 1, count: 100), size: Size(columns: 2, rows: 1))
        var asked: [Double] = []
        let host = TestHost(size: Size(columns: 12, rows: 2), capabilities: Capabilities(kittyGraphics: true)) {
            Image(image, faded: { opacity in
                asked.append(opacity)
                return TerminalImage(png: [UInt8](repeating: 2, count: 100), size: Size(columns: 2, rows: 1))
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .drawer(isPresented: panel.isOpen, width: 6) { Text("list") }
        }
        panel.isOpen = true
        host.update()
        for _ in 0..<12 { host.advance(by: .milliseconds(16)) }
        #expect(Set(asked) == [0.45])
        panel.isOpen = false
        host.update()
        for _ in 0..<12 { host.advance(by: .milliseconds(16)) }
        #expect(Set(asked) == [0.45])
        #expect(host.nextDeadline == nil)
    }
}
