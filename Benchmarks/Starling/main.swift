import Foundation
import Starling

// StarlingBench measures the framework alone: widths, wrapping, and building, diffing and writing a frame. Run it
// with `scripts/bench.sh StarlingBench`, or `swift run -c release StarlingBench [--report FILE]`.

/// What a benchmark measured: the number its bar judges, which is the 99th percentile of its samples, and more.
struct Measurement: Encodable {
    let name: String
    let unit: String
    let value: Double
    let bar: Double?
    let median: Double
    let maximum: Double
    let samples: Int
    /// The bytes each frame writes, where the measurement renders one.
    let bytes: Int?
}

/// Times `body` for `samples` runs after a few to warm up, in `unit`, and divides each time by `per`.
func measure(_ name: String, unit: String = "ms", bar: Double? = nil, samples: Int = 400, bytes: Int? = nil,
             per divisor: Double = 1, _ body: () -> Void) -> Measurement {
    for _ in 0..<20 { body() }
    let clock = ContinuousClock()
    var times: [Double] = []
    times.reserveCapacity(samples)
    for _ in 0..<samples {
        let elapsed = clock.measure(body)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        times.append((unit == "ms" ? seconds * 1e3 : seconds * 1e6) / divisor)
    }
    times.sort()
    let measurement = Measurement(name: name, unit: unit, value: times[min(times.count - 1, times.count * 99 / 100)],
                                  bar: bar, median: times[times.count / 2], maximum: times.last!, samples: samples,
                                  bytes: bytes)
    let judged = String(format: "%8.3f", measurement.value)
    let median = String(format: "%8.3f", measurement.median)
    let barText = bar.map { String(format: "  bar %g", $0) + (measurement.value > $0 ? "  OVER" : "") } ?? ""
    print("\(name.padding(toLength: 46, withPad: " ", startingAt: 0)) p99 \(judged) \(unit)  median \(median) \(unit)"
          + (bytes.map { "  \($0) bytes" } ?? "") + barText)
    return measurement
}

#if DEBUG
print("Run StarlingBench as a release build: swift run -c release StarlingBench")
exit(1)
#endif

var measurements: [Measurement] = []
let corpus = Corpus.text(characters: 64_000)
let thousands = Double(corpus.count) / 1000

measurements.append(measure("Measure 1,000 characters' widths", unit: "µs", per: thousands) {
    precondition(ColumnWidth.of(corpus) > 0)
})
measurements.append(measure("Wrap 1,000 characters at 80 columns", unit: "µs", per: thousands) {
    precondition(!corpus.wrapped(toWidth: 80).isEmpty)
})

let size = Size(columns: 200, rows: 60)
let canvas = Canvas(size: size)
var renderer = Renderer()
var output: [UInt8] = []
output.reserveCapacity(1 << 16)
var offset = 0

// Scrolling by a line changes nearly every cell, which makes it the heaviest frame there is.
let frameBytes = Frame.bytes(of: { offset += 1; Frame.draw(on: canvas, scrolledTo: offset) }, on: canvas, renderer: &renderer)
measurements.append(measure("Build and diff a 200×60 frame", bar: 4, bytes: frameBytes) {
    offset += 1
    Frame.draw(on: canvas, scrolledTo: offset)
    output.removeAll(keepingCapacity: true)
    renderer.render(canvas, into: &output)
})

renderer.invalidate()
let wholeBytes = Frame.bytes(of: {}, on: canvas, renderer: &renderer)
measurements.append(measure("Draw a 200×60 frame whole, as after a resize", bytes: wholeBytes) {
    renderer.invalidate()
    output.removeAll(keepingCapacity: true)
    renderer.render(canvas, into: &output)
})

var phase = 0
let shimmerBytes = Frame.bytes(of: { phase += 1; Frame.shimmer(on: canvas, phase: phase) }, on: canvas, renderer: &renderer)
measurements.append(measure("Diff a frame where a shimmer moves", unit: "µs", bytes: shimmerBytes) {
    phase += 1
    Frame.shimmer(on: canvas, phase: phase)
    output.removeAll(keepingCapacity: true)
    renderer.render(canvas, into: &output)
})

measurements.append(measure("Diff a frame where nothing changed", unit: "µs") {
    output.removeAll(keepingCapacity: true)
    renderer.render(canvas, into: &output)
    precondition(output.isEmpty)
})

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--report"), index + 1 < arguments.count {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let url = URL(filePath: arguments[index + 1])
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try encoder.encode(["measurements": measurements]).write(to: url)
}
