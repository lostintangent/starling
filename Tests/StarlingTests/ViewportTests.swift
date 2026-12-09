import Observation
import Testing
import Starling
import StarlingTesting

@MainActor
@Observable
private final class Feed {
    struct Item: Hashable { var id: Int; var text: String; var top: Int }
    var items: [Item] = []
    var heights: [Int: Int] = [:]
    var offset = 0
    var size: Size?
    var scrolled = 0

    init() {
        restack(["one two three", "four", "five six"])
    }

    func restack(_ texts: [String]) {
        var top = 0
        items = texts.enumerated().map { index, text in
            defer { top += heights[index] ?? 1 }
            return Item(id: index, text: text, top: top)
        }
    }
}

/// Which feed a viewport shows, as an app opens one channel's transcript in another's place.
@MainActor
@Observable
private final class Shelf {
    var feed = Feed()
}

@MainActor
@Suite struct ViewportTests {
    @Test func placesRowsWhereTheAppSaysAndReportsWhatItMeasures() {
        let feed = Feed()
        let host = TestHost(size: Size(columns: 6, rows: 4)) {
            Viewport(feed.items, id: \.id, top: \.top, offset: feed.offset,
                     onMeasure: { id, height in
                         feed.heights[id] = height
                         feed.restack(["one two three", "four", "five six"])
                     },
                     onResize: { feed.size = $0 },
                     onScroll: { feed.scrolled += $0 }) { item in Text(item.text) }
        }
        // The first frame measures, the app restacks from the heights, and the frame settles before it draws.
        #expect(host.screen == "one\ntwo\nthree\nfour")
        #expect(feed.heights == [0: 3, 1: 1, 2: 2])
        #expect(feed.size == Size(columns: 6, rows: 4))
        feed.offset = 3
        #expect(host.screen == "four\nfive\nsix")
        host.scroll(.down, at: Point(column: 0, row: 0))
        #expect(feed.scrolled == 3)
    }

    @Test func aModelTheAppPutsInAnothersPlaceLearnsTheSizeAndHeights() {
        let shelf = Shelf()
        let host = TestHost(size: Size(columns: 6, rows: 4)) {
            let feed = shelf.feed
            Viewport(feed.items, id: \.id, top: \.top, offset: 0,
                     onMeasure: { id, height in
                         guard feed.heights[id] != height else { return }
                         feed.heights[id] = height
                         feed.restack(["one two three", "four", "five six"])
                     },
                     onResize: { if feed.size != $0 { feed.size = $0 } }) { item in Text(item.text) }
        }
        #expect(shelf.feed.size == Size(columns: 6, rows: 4))
        // A new model of the same size, which no change in size or height would ever tell.
        shelf.feed = Feed()
        host.update()
        #expect(shelf.feed.size == Size(columns: 6, rows: 4) && shelf.feed.heights == [0: 3, 1: 1, 2: 2])
        #expect(host.screen == "one\ntwo\nthree\nfour")
    }
}
