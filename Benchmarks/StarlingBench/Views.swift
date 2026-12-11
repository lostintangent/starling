import Observation
import Starling

/// A screen like toy's built from views: a channel list beside a transcript of wrapped messages, with spinners, a
/// shimmering status and a composer.
@MainActor
@Observable
final class Screen {
    var offset = 0
    var draft = "Ship it once the bench is green"
    let messages = Frame.lines

    var visible: ArraySlice<String> { messages[(offset % 400)..<(offset % 400 + 56)] }
}

struct ScreenView: View {
    let screen: Screen

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading) {
                ForEach(0..<56) { index in
                    HStack(spacing: 1) {
                        Text(" \(index % 9) ").background(Frame.avatars[index % 4])
                        Text("channel-\(index)").lineLimit(1)
                        Spacer()
                        if index % 5 == 0 { ProgressView().foregroundStyle(.rgb(52, 211, 153)) }
                        Text("2m").foregroundStyle(.rgb(140, 140, 150))
                    }
                }
            }
            .frame(width: 30)
            .background(.rgb(36, 36, 44))
            Divider()
            VStack(alignment: .leading) {
                ForEach(Array(screen.visible.enumerated()), id: \.offset) { _, line in
                    Text(line).lineLimit(1)
                }
                Spacer()
                Text("2 agents are working · wiring the form").foregroundStyle(.rgb(140, 140, 150))
                    .shimmer(highlight: .rgb(240, 240, 240))
                TextField("", text: Bindable(screen).draft, axis: .vertical).textFieldStyle(.plain)
            }
            .padding(.horizontal, 1)
        }
    }
}

/// A channel of 5,000 messages, placed as toy places its transcript's rows: the model keeps where each row starts
/// from the heights the viewport measures, and gives the viewport only the rows that show.
@MainActor
@Observable
final class Transcript {
    struct Row: Hashable { let id: Int; let top: Int }

    let messages: [String]
    /// The content row at the viewport's top.
    var offset = 0
    let height = 60
    /// Each row's height, two lines until the viewport measures it.
    private var heights: [Int]
    private var tops: [Int] = []

    init(messages: [String]) {
        self.messages = messages
        heights = Array(repeating: 2, count: messages.count)
        restack()
    }

    var end: Int { tops.last! + heights.last! - height }

    var visible: [Row] {
        // The first row that ends below the top, found by halving.
        var low = 0, high = messages.count
        while low < high {
            let middle = (low + high) / 2
            if tops[middle] + heights[middle] <= offset { low = middle + 1 } else { high = middle }
        }
        var rows: [Row] = []
        var index = low
        while index < messages.count, tops[index] < offset + height {
            rows.append(Row(id: index, top: tops[index]))
            index += 1
        }
        return rows
    }

    func measured(_ id: Int, height: Int) {
        guard heights[id] != height else { return }
        heights[id] = height
        restack()
    }

    private func restack() {
        var top = 0
        tops = heights.map { height in
            defer { top += height }
            return top
        }
    }
}

struct TranscriptView: View {
    let transcript: Transcript

    var body: some View {
        Viewport(transcript.visible, id: \.id, top: \.top, offset: transcript.offset,
                 onMeasure: { transcript.measured($0, height: $1) }) { row in
            VStack(alignment: .leading) {
                Text("\(Text("Ada").bold()) → \(Text("Lead").foregroundStyle(.rgb(140, 140, 150))) · 2:41 PM")
                Text(transcript.messages[row.id])
            }
            .padding(.leading, 4)
        }
    }
}
