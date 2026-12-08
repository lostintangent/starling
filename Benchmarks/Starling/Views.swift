import Observation
import Starling

/// A screen like toy's built from views: a channel list beside a transcript of wrapped messages, with spinners, a
/// shimmering status and a composer.
@MainActor
@Observable
final class Screen {
    var offset = 0
    let draft = EditableText("Ship it once the bench is green")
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
                TextEditor(screen.draft)
            }
            .padding(.horizontal, 1)
        }
    }
}

/// A transcript of 5,000 wrapped messages in a list, as toy scrolls a busy channel.
struct TranscriptView: View {
    let messages: [String]
    let position: ScrollPosition

    var body: some View {
        List(messages.indices, id: \.self) { index in
            VStack(alignment: .leading) {
                Text("\(Text("Ada").bold()) → \(Text("Lead").foregroundStyle(.rgb(140, 140, 150))) · 2:41 PM")
                Text(messages[index])
            }
            .padding(.leading, 4)
        }
        .scrollPosition(position)
    }
}
