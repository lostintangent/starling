// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Starling",
    platforms: [.macOS("27.0")],
    products: [
        // Views, layout, focus, motion and the terminal they draw in.
        .library(name: "Starling", targets: ["Starling"]),
        // A test terminal, a test host and a pseudo-terminal, for testing what an app built on Starling draws.
        .library(name: "StarlingTesting", targets: ["StarlingTesting"]),
        // Syntax highlighting for code and Markdown, which an app that doesn't highlight never builds.
        .library(name: "StarlingSyntax", targets: ["StarlingSyntax"]),
    ],
    targets: [
        .target(name: "Starling"),
        .target(name: "StarlingTesting", dependencies: ["Starling"]),
        .target(name: "StarlingSyntax", dependencies: ["Starling"]),
        .testTarget(name: "StarlingTests", dependencies: ["Starling", "StarlingTesting", "StarlingSyntax", "StarlingFixture"],
                    exclude: ["Fixtures"]),
        // A Starling app the tests run in a terminal of its own, to see how it ends.
        .executableTarget(name: "StarlingFixture", dependencies: ["Starling"], path: "Tests/StarlingFixture"),
        // What a frame costs. Run it with swift run -c release StarlingBench.
        .executableTarget(name: "StarlingBench", dependencies: ["Starling"], path: "Benchmarks/StarlingBench"),
    ],
    swiftLanguageModes: [.v6]
)
