# Starling

Starling is a Swift framework for terminal apps, with SwiftUI's vocabulary and a renderer that writes only what changed. [The README](README.md) tours what it does, and [How Starling works](docs/starling.md) is the source of truth for how: the loop, layout, input, the renderer, the probe and every terminal's quirks. When a change alters a decision it records, update it in the same change.

## Layout

- [`Sources/Starling`](Sources/Starling) is the framework, in folders for its parts: `Terminal`, `Input`, `Text`, `Rendering`, `Images`, `Layout`, `Views` and `Motion`.
- [`Sources/StarlingTesting`](Sources/StarlingTesting) is its test kit: the test terminal, the test host and the pseudo-terminal.
- [`Tests/StarlingTests`](Tests/StarlingTests) proves the framework, and [`Tests/StarlingFixture`](Tests/StarlingFixture) is a small app the tests run in a terminal of their own.
- [`Benchmarks/StarlingBench`](Benchmarks/StarlingBench) measures what a frame costs.

## Principles

- Starling imports only the system's own libraries. Anything an app needs from elsewhere stays in the app.
- Use SwiftUI's names wherever the behavior matches, and a new concept only where a terminal needs one. Each concept has one word across the code and the docs.
- Smart defaults in the higher-level views, with a modifier for the special case: a `List` scrolls, selects and lights on hover with nothing to wire up.
- Each piece of state lives in one place, and nothing is left over from an approach the code moved past.
- Write the newest Swift: Swift 6.4 with the Swift 6 language mode, macOS 27 and nothing older, with no availability checks. Observation for state, structured concurrency with views on the main actor, value types first, and Swift Testing.
- Speed is a feature. Nothing runs while nothing changes, and a change made for speed shows StarlingBench against main.
- Status never relies on color alone, and motion always respects reduced motion.

## Building and testing

Build and test with Xcode 27's full toolchain, since Command Line Tools lack Swift Testing's macros.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test                                   # or scripts/test.sh, which CI runs
scripts/test.sh --skip-build --filter List   # runs what's built again, in half a second
swift run -c release StarlingBench --quick   # 30 samples of each, for a look while editing
swift run -c release StarlingBench           # 200 samples, for the numbers to publish
```

`scripts/test.sh` builds StarlingTests alone and runs them through Swift Testing's helper directly, without `swift test`'s second and a half of starting up. CI restores each job's build folder from the last run and gives every file the time of the commit that last changed it, so a push compiles only what it changed.

The loop has bars of its own, held like the benchmarks' and judged on a quiet reference M1 Max: a one-line edit in `Sources/Starling` to green tests in 4 s, and a push to `main` to the test job's result in 45 s once CI's cache is warm. That bar needs SwiftPM's native build system, which the test job uses because it starts 20 s sooner on a fresh runner than Swift Build, though SwiftPM has deprecated it. Once SwiftPM removes it, the job goes back to Swift Build and the bar to 60 s. The bench job runs beside it on Swift Build and isn't judged.

Tests wait on signals and the test clock, never on elapsed time, and run in parallel, so a slow case that can stand alone is a test or an argument of its own. A test earns its place by catching what none of the others would, and its name says what. A property test checks that every diff the renderer writes, applied to the test terminal, equals a full redraw, and another that every frame laid out from what changed draws what a tree built fresh would.

The width table in `Sources/Starling/Text/ColumnWidth+Table.swift` is generated: `bun Tests/StarlingTests/Fixtures/generate-widths.mjs`.

## Shipping a change

- Work on `main` in small commits, each as soon as it builds and passes, and push it at once.
- Before pushing a change to `Sources`, run `scripts/test.sh` here, then the whole test suite, end-to-end tests included, of each app that builds on Starling (today that's `toy`, in lostintangent/toy-box-cli), in a checkout of it that runs `swift package edit starling --path <this checkout>`. Apps take Starling from `main`, so a red `main` here is the first thing to fix.
- Apps pin Starling in their own `Package.resolved`. A change that alters a public API says so in its message, so an app's bump knows what to change.
- Commit messages use the imperative mood and say what changed and why.
