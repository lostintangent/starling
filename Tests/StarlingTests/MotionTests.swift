import Foundation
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
        let host = TestHost(size: Size(columns: 10, rows: 1), wallClock: Date(timeIntervalSince1970: 30)) {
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
        let host = TestHost(size: Size(columns: 10, rows: 1), reduceMotion: true, wallClock: Date(timeIntervalSince1970: 1000)) {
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

    @Test func aDrawerSlidesInDimmingWhatsUnderIt() {
        let panel = Panel()
        let host = TestHost(size: Size(columns: 12, rows: 2), foreground: .rgb(200, 200, 200), background: .rgb(0, 0, 0)) {
            Text("transcript").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .drawer(isPresented: Bindable(panel).isOpen, width: 6) {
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
            .drawer(isPresented: Bindable(panel).isOpen, width: 6) { Text("list") }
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

    /// A panel over a dimmed screen, as a viewer or a form, sends a picture under it once dimmed as it opens and
    /// nothing as it closes, since the terminal still has the picture as it was.
    @Test func aPictureUnderAPanelIsSentOnceDimmedAndNotAgainAsItCloses() {
        let panel = Panel()
        let picture = TerminalImage(png: [UInt8](repeating: 1, count: 100), size: Size(columns: 2, rows: 1))
        var variants: [Double: TerminalImage] = [:]
        let host = TestHost(size: Size(columns: 12, rows: 3), capabilities: Capabilities(kittyGraphics: true)) {
            VStack(alignment: .leading, spacing: 0) {
                Text("transcript")
                Image(picture, faded: { opacity in
                    if let variant = variants[opacity] { return variant }
                    let variant = TerminalImage(png: [UInt8](repeating: 2, count: 100), size: Size(columns: 2, rows: 1))
                    variants[opacity] = variant
                    return variant
                })
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dimmed(panel.isOpen)
            .overlay { if panel.isOpen { Text("panel") } }
        }
        #expect(host.terminal.imagesSent == [picture.id])
        panel.isOpen = true
        host.update()
        for _ in 0..<12 { host.advance(by: .milliseconds(16)) }
        let dimmed = try! #require(variants[0.45])
        #expect(host.terminal.imagesSent == [picture.id, dimmed.id])
        panel.isOpen = false
        host.update()
        for _ in 0..<12 { host.advance(by: .milliseconds(16)) }
        #expect(host.terminal.imagesSent == [picture.id, dimmed.id])
        #expect(host.nextDeadline == nil)
    }
}
