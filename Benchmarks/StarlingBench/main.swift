import Foundation
import Starling

// StarlingBench measures the framework alone: widths, wrapping, and building, diffing and writing a frame. Run it
// with `swift run -c release StarlingBench [--quick] [--report FILE]`. `--quick` takes 30 samples of each, for a look
// while editing, and the full run's 200 make the numbers to publish.

/// What a benchmark measured. Its value, which the bar judges, is the 99th percentile of the thread's CPU time, since
/// wall time counts whatever else the Mac is running. Wall time's median and 99th percentile stand beside it.
struct Measurement: Encodable {
    let name: String
    let unit: String
    let value: Double
    let bar: Double?
    let median: Double
    let maximum: Double
    let wallMedian: Double
    let wallP99: Double
    let samples: Int
    /// The bytes each frame writes, where the measurement renders one.
    let bytes: Int?
}

/// The CPU time this thread has used, in seconds.
func threadTime() -> Double {
    var time = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
    return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
}

let isQuick = CommandLine.arguments.contains("--quick")

/// Times `body` for `samples` runs after a few to warm up, in `unit`, and divides each time by `per`.
func measure(_ name: String, unit: String = "ms", bar: Double? = nil, samples: Int = isQuick ? 30 : 200,
             bytes: Int? = nil, per divisor: Double = 1, _ body: () -> Void) -> Measurement {
    // Warming up takes at least 10 ms too, which brings the core up to speed after whatever ran before.
    let clock = ContinuousClock()
    let warm = clock.now + .milliseconds(10)
    for _ in 0..<(isQuick ? 5 : 10) { body() }
    while clock.now < warm { body() }
    let scale = (unit == "ms" ? 1e3 : 1e6) / divisor
    var times: [Double] = [], walls: [Double] = []
    times.reserveCapacity(samples)
    walls.reserveCapacity(samples)
    for _ in 0..<samples {
        let start = threadTime()
        let elapsed = clock.measure(body)
        times.append((threadTime() - start) * scale)
        walls.append((Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18) * scale)
    }
    times.sort()
    walls.sort()
    let p99 = min(samples - 1, samples * 99 / 100)
    let measurement = Measurement(name: name, unit: unit, value: times[p99], bar: bar, median: times[samples / 2],
                                  maximum: times.last!, wallMedian: walls[samples / 2], wallP99: walls[p99],
                                  samples: samples, bytes: bytes)
    let judged = String(format: "%8.3f", measurement.value)
    let median = String(format: "%8.3f", measurement.median)
    let barText = bar.map { String(format: "  bar %g", $0) + (measurement.value > $0 ? "  OVER" : "") } ?? ""
    let wall = String(format: "%8.3f", measurement.wallP99)
    print("\(name.padding(toLength: 46, withPad: " ", startingAt: 0)) p99 \(judged) \(unit)  median \(median) \(unit)"
          + "  wall p99 \(wall)"
          + (bytes.map { "  \($0) bytes" } ?? "") + barText)
    return measurement
}

#if DEBUG
let isOptimized = false
#else
let isOptimized = true
#endif
guard isOptimized else {
    print("Run StarlingBench as a release build: swift run -c release StarlingBench")
    exit(1)
}

var measurements: [Measurement] = []
let corpus = Corpus.text(characters: 64_000)
let thousands = Double(corpus.count) / 1000

measurements.append(measure("Measure 1,000 characters' widths", unit: "µs", per: thousands) {
    precondition(ColumnWidth.of(corpus) > 0)
})
measurements.append(measure("Wrap 1,000 characters at 80 columns", unit: "µs", per: thousands) {
    precondition(!corpus.wrapped(toWidth: 80).isEmpty)
})
// Text in one script throughout, measured and wrapped.
for (name, text) in [("Japanese", Corpus.text(characters: 16_000, of: Corpus.japanese, separator: "")),
                     ("emoji", Corpus.text(characters: 16_000, of: Corpus.emoji)),
                     ("mixed text", Corpus.text(characters: 16_000, of: Corpus.mixed))] {
    measurements.append(measure("Measure and wrap 1,000 characters of \(name)", unit: "µs",
                                per: Double(text.count) / 1000) {
        precondition(ColumnWidth.of(text) > 0 && !text.wrapped(toWidth: 80).isEmpty)
    })
}

let size = Size(columns: 200, rows: 60)
let buffer = Buffer(size: size)
// A terminal with truecolor and synchronized output, but without left and right margins.
let terminal = Capabilities(synchronizedOutput: true, colorDepth: .truecolor)
var renderer = Renderer(capabilities: terminal)
var output: [UInt8] = []
output.reserveCapacity(1 << 16)
var offset = 0

// Scrolling by a line changes nearly every cell, which makes it the heaviest frame there is. Its bytes are counted
// once the terminal shows the frame before, as every sample's are.
_ = Frame.bytes(of: { Frame.draw(on: buffer, scrolledTo: offset) }, on: buffer, renderer: &renderer)
let frameBytes = Frame.bytes(of: { offset += 1; Frame.draw(on: buffer, scrolledTo: offset) }, on: buffer, renderer: &renderer)
measurements.append(measure("Build and diff a 200×60 frame", bar: 4, bytes: frameBytes) {
    offset += 1
    Frame.draw(on: buffer, scrolledTo: offset)
    output.removeAll(keepingCapacity: true)
    renderer.render(buffer, into: &output)
})

// The same scroll where the terminal takes left and right margins, as Ghostty does, so the transcript's columns
// scroll as a band and only the line that comes into view is written.
var scrollingRenderer = Renderer(capabilities: Capabilities(synchronizedOutput: true, leftRightMargins: true,
                                                               colorDepth: .truecolor))
_ = Frame.bytes(of: {}, on: buffer, renderer: &scrollingRenderer)
let scrollBytes = Frame.bytes(of: { offset += 1; Frame.draw(on: buffer, scrolledTo: offset) }, on: buffer,
                              renderer: &scrollingRenderer)
measurements.append(measure("Build and diff a 200×60 frame that scrolls a band", bar: 4, bytes: scrollBytes) {
    offset += 1
    Frame.draw(on: buffer, scrolledTo: offset)
    output.removeAll(keepingCapacity: true)
    scrollingRenderer.render(buffer, into: &output)
})

renderer.invalidate()
let wholeBytes = Frame.bytes(of: {}, on: buffer, renderer: &renderer)
measurements.append(measure("Draw a 200×60 frame whole, as after a resize", bytes: wholeBytes) {
    renderer.invalidate()
    output.removeAll(keepingCapacity: true)
    renderer.render(buffer, into: &output)
})

var phase = 0
let shimmerBytes = Frame.bytes(of: { phase += 1; Frame.shimmer(on: buffer, phase: phase) }, on: buffer, renderer: &renderer)
measurements.append(measure("Diff a frame where a shimmer moves", unit: "µs", bytes: shimmerBytes) {
    phase += 1
    Frame.shimmer(on: buffer, phase: phase)
    output.removeAll(keepingCapacity: true)
    renderer.render(buffer, into: &output)
})

measurements.append(measure("Diff a frame where nothing changed", unit: "µs") {
    output.removeAll(keepingCapacity: true)
    renderer.render(buffer, into: &output)
    precondition(output.isEmpty)
})

// The same screen through views: a whole frame from nothing, as after a resize, then a scroll that changes every
// message, then a moment when only the spinners move.
let screen = Screen()
let tree = ViewTree(size: size, environment: EnvironmentValues(), content: ScreenView(screen: screen))
var viewRenderer = Renderer(capabilities: terminal)
var time = Duration.zero
var width = 0
measurements.append(measure("Lay out and draw a 200×60 screen of views whole") {
    // Each sample resizes by a column, which lays out and draws every view. The widths cycle through more than a
    // node keeps sizes for, so none is laid out from what it cached at that width before.
    width = (width + 1) % 12
    tree.resize(to: Size(columns: 189 + width, rows: 60))
    tree.update()
    output.removeAll(keepingCapacity: true)
    viewRenderer.render(tree.buffer, into: &output)
})
// Scrolling a channel: a viewport over 5,000 messages moves a line, and only the rows that come into view are built.
let channel = Transcript(messages: (0..<5000).map { Frame.lines[$0 % Frame.lines.count] })
let transcript = ViewTree(size: size, environment: EnvironmentValues(), content: TranscriptView(transcript: channel))
transcript.update()
channel.offset = channel.end
transcript.update()
var transcriptRenderer = Renderer(capabilities: terminal)
var direction = -1
measurements.append(measure("Scroll a 5,000-message transcript by a line", bar: 4) {
    if channel.offset >= channel.end { direction = -1 } else if channel.offset <= 0 { direction = 1 }
    channel.offset += direction
    transcript.update()
    output.removeAll(keepingCapacity: true)
    transcriptRenderer.render(transcript.buffer, into: &output)
    precondition(!output.isEmpty)
})
measurements.append(measure("Evaluate every view on a 200×60 screen again") {
    screen.offset += 1
    tree.update()
    output.removeAll(keepingCapacity: true)
    viewRenderer.render(tree.buffer, into: &output)
})
measurements.append(measure("Turn a screen of views' spinners", unit: "µs") {
    time += .milliseconds(150)
    tree.advance(to: time)
    tree.update()
    output.removeAll(keepingCapacity: true)
    viewRenderer.render(tree.buffer, into: &output)
})

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--report"), index + 1 < arguments.count {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let url = URL(filePath: arguments[index + 1])
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try encoder.encode(["measurements": measurements]).write(to: url)
}
