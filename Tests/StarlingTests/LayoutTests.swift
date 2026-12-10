import Observation
import Testing
@testable import Starling
import StarlingTesting

@MainActor
@Observable
private final class Mentioning {
    var isOpen = true
    var picked: [String] = []
    var status = "status"
}

/// A status line that reads the status itself, so a change to it evaluates only the line.
private struct StatusLine: View {
    let model: Mentioning
    var body: some View { Text(model.status) }
}

@MainActor
@Observable
private final class Typing {
    var draft = "hi"
}

/// What's typed, which only this view reads.
private struct Draft: View {
    let typing: Typing

    var body: some View { Text(typing.draft) }
}

@MainActor
@Observable
private final class Growing {
    var heading = "head"
    var rows = 1
}

/// Rows that read their count themselves.
private struct GrowingRows: View {
    let growing: Growing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<growing.rows, id: \.self) { Text("row \($0)") }
        }
    }
}

/// A view its parent gives the same value every time, so it's only evaluated again when what it reads changes.
private struct GrowingSection: View, Equatable {
    let growing: Growing

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.growing === rhs.growing }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("words")
            GrowingRows(growing: growing)
        }
    }
}

private struct GrowingAncestor: View {
    let growing: Growing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(growing.heading)
            GrowingSection(growing: growing)
            Text("foot")
        }
    }
}

/// A view that counts the times it's placed.
private struct Placed: View, Primitive {
    final class Count { var value = 0 }
    let count: Count

    var body: Never { fatalError() }

    func sizeThatFits(_ proposal: ProposedViewSize, of node: Node, in tree: ViewTree) -> Size {
        Size(columns: 4, rows: 1)
    }

    func placeSubviews(of node: Node, in bounds: Rect, tree: ViewTree) { count.value += 1 }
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

    @Test func aChangeLaysOutOnlyAsFarAsTheNearestAncestorWhoseSizeHolds() {
        let typing = Typing(), placed = Placed.Count()
        let host = TestHost(size: Size(columns: 30, rows: 2)) {
            VStack(alignment: .leading) {
                Placed(count: placed)
                HStack(spacing: 1) { Draft(typing: typing); Spacer(); Text("⏎") }.frame(width: 20)
            }
        }
        #expect(placed.value == 1)
        // The draft grows, but its row is as wide as ever, so nothing outside the row is placed again.
        typing.draft = "hello there"
        #expect(host.screen == "\nhello there        ⏎")
        #expect(placed.value == 1)
    }

    @Test(arguments: [false, true])
    func aViewGrowingInTheFrameItsAncestorChangesMovesWhatsBelowIt(ancestorChanges: Bool) {
        let growing = Growing()
        let host = TestHost(size: Size(columns: 20, rows: 8)) {
            GrowingAncestor(growing: growing).frame(width: 20, height: 8, alignment: .topLeading)
        }
        #expect(host.screen == "head\nwords\nrow 0\nfoot")
        // The rows grow under a view that compares equal, and isn't evaluated again, so only its cached size knows
        // what's inside it. When the ancestor changes too, it's laid out first, and must not place what's inside from
        // that cached size.
        growing.rows = 3
        if ancestorChanges { growing.heading = "head again" }
        #expect(host.screen == "\(growing.heading)\nwords\nrow 0\nrow 1\nrow 2\nfoot")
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

    @Test func aPopoverTallerThanEitherSideMovesOverItsAnchorJustEnoughToStayWhole() {
        let host = TestHost(size: Size(columns: 12, rows: 6)) {
            VStack(alignment: .leading, spacing: 0) {
                Text("first")
                Text("> row").popover(isPresented: true, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("1 one")
                        Text("2 two")
                        Text("3 three")
                        Text("4 four")
                    }
                }
                Spacer()
            }
            .safeAreaInset(edge: .bottom) { Text("status") }
        }
        // One row above the field and three below it hold neither side's four, so it rises over the field only as
        // far as it needs to end above the status line.
        #expect(host.screen == "first\n1 one\n2 two\n3 three\n4 four\nstatus")
    }

    @Test func aPopoverBesideItsAnchorStaysAboveTheInsetAndFlipsWhereTheresNoRoom() {
        let model = Mentioning()
        let host = TestHost(size: Size(columns: 10, rows: 5)) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("one")
                    Text("two").frame(width: 4, alignment: .leading).popover(isPresented: true, arrowEdge: .trailing) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("a")
                            Text("b")
                            Text("c")
                        }
                    }
                }
                Spacer()
            }
            .safeAreaInset(edge: .bottom) { StatusLine(model: model) }
        }
        // Its top lines up with the anchor's, right of it, and it moves up only as far as it needs to stay above the
        // inset.
        #expect(host.screen == "one\ntwo a\n    b\n    c\nstatus")
        // When the inset grows, it moves up again, though its anchor stays put.
        model.status = "status\nmore"
        #expect(host.screen == "one a\ntwo b\n    c\nstatus\nmore")

        // With no room on the trailing side, it opens on the leading side.
        let flipped = TestHost(size: Size(columns: 8, rows: 1)) {
            HStack(spacing: 0) {
                Spacer()
                Text("ab").popover(isPresented: true, arrowEdge: .trailing) { Text("x") }
            }
        }
        #expect(flipped.screen == "     xab")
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
