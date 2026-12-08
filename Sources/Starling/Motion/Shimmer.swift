extension View {
    /// Sweeps a highlight five cells wide along the text inside, from its own ink to `highlight` and back, a cell
    /// every 50 ms, resting 18 cells' worth between sweeps. `.default` is the terminal's own ink. Under reduced motion
    /// the text holds still in its own ink.
    public func shimmer(_ isActive: Bool = true, highlight: Color = .default) -> some View {
        ShimmerView(isActive: isActive, highlight: highlight, content: self)
    }
}

/// Where a shimmer's highlight is in its sweep, and its color.
struct Shimmer: Hashable {
    /// The cells the highlight has moved since the clock began.
    var step: Int
    var highlight: Color

    static let interval = Duration.milliseconds(50)
    static let rest = 18

    /// How far toward the highlight the cell at `column` of text `width` cells wide is, from 0 to 1. The highlight
    /// enters from before the text's first cell and leaves after its last, then rests.
    func amount(at column: Int, width: Int) -> Double {
        let center = step % (width + 4 + Self.rest) - 2
        return switch abs(column - center) {
        case 0: 1
        case 1: 0.66
        case 2: 0.33
        default: 0
        }
    }
}

struct ShimmerView<Content: View>: View {
    @Environment(\.reduceMotion) private var reduceMotion
    let isActive: Bool
    let highlight: Color
    let content: Content

    var body: some View {
        if isActive && !reduceMotion {
            TimelineView(.periodic(by: Shimmer.interval)) { context in
                ShimmerPhase(step: Int((context.time / Shimmer.interval).rounded(.down)), highlight: highlight,
                             content: content)
            }
        } else {
            content
        }
    }
}

/// Gives the text inside a shimmer's highlight at one step of its sweep.
struct ShimmerPhase<Content: View>: View, TransparentModifier {
    let step: Int
    let highlight: Color
    let content: Content

    func inherit(_ inherited: inout Inherited) {
        inherited.shimmer = Shimmer(step: step, highlight: highlight)
    }
}

// A container or modifier is Equatable when what it holds is, so a row that hasn't changed skips its subtree.
extension ShimmerPhase: @MainActor Equatable where Content: Equatable {}
