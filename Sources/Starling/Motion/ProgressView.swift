/// A spinner, for work underway: ten braille frames, one every 150 ms, and every spinner on screen in step. Under
/// reduced motion it's `⋯`, held still. Its ink is the style it inherits, so `.foregroundStyle` colors it.
public struct ProgressView: View, @MainActor Equatable {
    @Environment(\.reduceMotion) private var reduceMotion

    public init() {}

    static let frames: [Character] = Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")
    static let interval = Duration.milliseconds(150)

    public var body: some View {
        if reduceMotion {
            Text("⋯")
        } else {
            TimelineView(.periodic(by: Self.interval)) { context in
                Text(String(Self.frames[Int((context.time / Self.interval).rounded(.down)) % Self.frames.count]))
            }
        }
    }
}
