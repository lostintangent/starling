<p align="center"><img src="docs/Starling-logo.png" alt="The Starling mark, a starling with violet, teal and green wings, a terminal chevron in the front one, and star speckles on its black breast" width="240"></p>

# Starling

Starling is a Swift framework for building terminal apps that feel as polished as a native app. You write views the way you would in SwiftUI, with stacks, lists, modifiers, `@Observable` models and `@Environment`, and Starling turns them into a full-screen TUI that's fast, mouse-friendly and as good-looking as your terminal allows.

Under the hood, Starling turns your state into the cells a terminal draws, and the terminal's input into events, and between frames it does nothing at all. It's written in Swift 6 with no dependencies beyond the system's own libraries.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/lostintangent/toy-box-cli/main/docs/hero-dark.png">
  <img src="https://raw.githubusercontent.com/lostintangent/toy-box-cli/main/docs/hero-light.png" alt="toy, a Starling app, in a Mutation window: a channel list with two servers, a channel open with two floor plans drawn as real pictures, reaction chips with faces, and an overview of the team and its tasks">
</picture>
</p>

> That's [`toy`](https://github.com/lostintangent/toy-box-cli), the terminal client for [Toy Box](https://github.com/lostintangent/toy-box), running in [Mutation](https://github.com/lostintangent/mutation) (a Mac terminal built on [Thrush](https://github.com/lostintangent/thrush)). Starling was originally built for `toy`, but seemed useful enough to publish on its own 💪

## Features

- **SwiftUI, for the terminal:** If you've written SwiftUI, you already know how to write a Starling app. `Text`, `HStack`, `List`, `Form`, `TextField`, `TextEditor`, `.padding`, `.popover`, `.contextMenu`, `@Environment`, `.task(id:)` and `.onChange` all work the way you'd expect, and Observation tracks what each view reads, so there's nothing to wire up.
- **Fast by design:** Starling apps feel instant, because work happens only when something changes, and only for what changed: the views whose data changed evaluate again, and the cells that changed get written. A full 200 by 60 frame builds and diffs in under half a millisecond, a scroll writes about a hundred bytes, and an idle app draws no frames at all.
- **Keyboard and mouse, both first class:** Your app feels at home whether people type or point. Focus moves between views as in SwiftUI, clicks land on the view under the pointer, list rows and anything tappable light up on hover, drags follow the pointer, and the wheel scrolls with a spring.
- **Real pictures:** Avatars and attachments show up as real images. Starling draws them with kitty's graphics protocol or iTerm2's inline images, and falls back to half blocks everywhere else, so they look right in Mutation, Ghostty, iTerm2, kitty, WezTerm and Terminal.app alike.
- **Everything a terminal can do:** Starling finds out what your terminal supports and quietly uses the best of it: links, the clipboard (even over SSH and tmux), the tab's title and progress, desktop notifications, light and dark detection, and handing the terminal to `$EDITOR` and back.
- **Motion that costs nothing at rest:** Spinners, shimmers, drawers and springs give an app life, and they all run off one clock that ticks only while something moves. Every one of them respects reduced motion.
- **Testable:** You can test what people actually see. StarlingTesting renders your views into a test terminal you can read cell by cell, with a test clock, and runs whole apps in a pseudo-terminal.

## Build your first app

Starling needs macOS 27 and Swift 6.4. Add the package, and link the `Starling` product to your executable target.

```swift
.package(url: "https://github.com/lostintangent/starling", branch: "main")
```

An app is a type whose `body` is a view, and `run` takes over the terminal until it quits, then gives it back exactly as it was. Here's a counter that goes up and down with the arrow keys.

```swift
import Observation
import Starling

@MainActor
@Observable
final class Tally {
    var count = 0
}

struct TallyApp: App {
    let tally = Tally()

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Count: \(Text("\(tally.count)").bold())")
            Text("↑ more  ↓ less  ⌃C quit").foregroundStyle(.palette(8))
        }
        .padding(1)
        .onKeyPress(.up) {
            tally.count += 1
            return .handled
        }
        .onKeyPress(.down) {
            tally.count -= 1
            return .handled
        }
    }
}

try await TallyApp.run { TallyApp() }
```

When `count` changes, the app's `body` evaluates again, since it read `count`, any view that comes back unchanged skips its subtree, and only the cells that changed get written. ⌃C quits and ⌃Z suspends, unless a view handles them, and the terminal comes back however the app exits, even when it crashes.

There's no `@State`, so keep state, even a toggle's, in an `@Observable` model like `Tally`, and hand it to the views that need it.

## Lay out a screen

Layout is SwiftUI's, in whole cells: a parent proposes a size, the child picks its own, and stacks, frames, padding, spacers and overlays arrange the rest. A `List` only builds the rows around what it shows, so 10,000 rows cost about what a screenful does, and with a selection, the arrow keys (and `j` and `k`) move through it. As in SwiftUI, a `ForEach` row is selected by its id, and any other row by its `.tag`. `.focused` decides which view the keyboard goes to.

```swift
// Workspace is an @Observable model with the channels, the open one, the draft, a Focus, and send().
struct ChannelsApp: App {
    let workspace = Workspace()

    var body: some View {
        HStack(alignment: .top, spacing: 1) {
            List(workspace.channels, id: \.self, selection: Bindable(workspace).open) { channel in
                Text("# \(channel)").bold(channel == workspace.open)
            }
            .frame(width: 20)
            .focused(workspace.focus, equals: .list)

            VStack(alignment: .leading) {
                Text(workspace.open.map { "Talking in #\($0)" } ?? "Pick a channel")
                Spacer()
                TextField("Message", text: Bindable(workspace).draft, axis: .vertical)
                    .lineLimit(1...6)
                    .onSubmit { workspace.send() }
                    .focused(workspace.focus, equals: .composer)
            }
        }
        .hoverHighlight(0.04)
    }
}
```

`TextField` and `TextEditor` mean what they do in SwiftUI. A `TextField` with a vertical axis grows a line at a time before it scrolls, and Enter submits it through `.onSubmit`, as a composer's should, while a `TextEditor` is a document that fills its frame, where Enter adds a line and the wheel scrolls, and `.lineStyle` highlights the lines on screen with `Text`'s own styles. The `StarlingSyntax` product, which an app takes only if it highlights, does that for Markdown and a dozen code languages, with `.syntaxHighlighting` on an editor and `Text(code:language:)` for a block. Both edit the way a terminal person expects, with ⌃A, ⌃E, ⌃W, ⌃U and Alt and the arrows by word, as well as the Mac's ⌘ and Home and End along a line or the whole text, and Shift with any of them to select, and a `TextSelection` binding lets the app read and place the caret. A click puts the caret where you clicked. `Button` runs its action when it's clicked, and lights under the pointer. `Form` lines up labeled `TextField`s and `Picker`s, `.drawer` slides a pane in from the edge, `.popover` floats a menu over whatever's around it and closes when you click away, or opens where the pointer rests, `.contextMenu` opens a Mac menu of `Button`s and `Divider`s where you right-click, with each `.keyboardShortcut` beside its title and a `.destructive` role in red, and `.dimmed` dims what's under a panel. Clicking any control gives it the keyboard, just as you'd expect.

## Use the terminal's features

Starling probes the terminal once at launch, and then quietly uses the best of what it supports. Each of these degrades gracefully where a terminal can't do it.

```swift
struct Status: View {
    let unread: Int
    let isWorking: Bool

    var body: some View {
        HStack(spacing: 1) {
            if isWorking { ProgressView() }
            Text("docs").link("https://github.com/lostintangent/starling").underline()
            Button("copy") { Clipboard.copy("Hello from Starling") }
        }
        .terminalTitle(unread > 0 ? "(\(unread)) Channels" : "Channels")
        .terminalProgress(isWorking)
    }
}
```

- **Pictures:** `Image` draws a `TerminalImage`, which is PNG bytes made for a box of cells at the size in `@Environment(\.cellPixels)`. It's sent once, and then scrolls, clips and diffs like text. To draw one, such as an avatar, an `ImageRenderer` renders a `Canvas { context, size in }`, which fills and strokes `Path`s, clips, fades layers and draws text as SwiftUI's graphics context does.
- **The clipboard:** `Clipboard.copy` uses `pbcopy` on your own Mac, OSC 52 over SSH, and tmux's buffer inside tmux.
- **Notifications:** `.terminalNotification(id:title:body:)` posts once, and only while the terminal isn't focused.
- **Other programs:** `@Environment(\.runInTerminal)` hands the terminal to a program like `$EDITOR` and takes it back when it exits. `quitKeepingScreen` lets an app exec its next version without the shell ever flashing in between.
- **tmux:** Starling asks tmux what terminal it's drawing for, passes images and notifications through to it, and learns your prefix keys so you can show them.

A view reads what Starling knows about the terminal with `@Environment`: its size, colors and capabilities, a cell's pixels, and actions such as `quit`. The environment is the terminal's alone, so an app hands its own models to its views as values.

## Make it move

Every motion reads the same clock, so every spinner turns in step, and the clock only ticks while something is moving. Under `--reduce-motion`, or while the terminal isn't focused, each one simply shows where it ends.

| Motion | View |
| --- | --- |
| A spinner | `ProgressView()` |
| A highlight sweeping along a status | `.shimmer()` |
| A list springing to where you scrolled | `List` with a `ScrollPosition` |
| A pane sliding in, and the screen dimming | `.drawer(isPresented:edge:width:)` and `.dimmed(_:)` |
| Anything on a schedule | `TimelineView` |

## Test what it draws

`StarlingTesting` is a second library in this package, for testing an app built on Starling. `TestHost` runs your views into a test terminal, so a test sends keys, clicks and pastes, steps a test clock, and then reads the screen back cell by cell, colors and all. The test terminal takes the cells your views drew straight from them, and `rendersBytes: true` sends each frame through the real renderer instead, for a test of the bytes themselves.

```swift
import Starling
import StarlingTesting
import Testing

@MainActor
@Test func theArrowsCount() throws {
    let app = TallyApp()
    let host = TestHost(size: Size(columns: 30, rows: 5)) { app.body }
    host.press(.up)
    host.press(.up)
    #expect(host.screen.contains("Count: 2"))
    let count = try #require(host.point(of: "2"))
    #expect(host.terminal.style(at: count).attributes.contains(.bold))
}
```

`host.svg()` draws the screen as a picture, which makes for great snapshot tests. And for end-to-end tests, `PseudoTerminal` runs your real binary in a pseudo-terminal, answers its probe as Ghostty, Thrush or a plain terminal would, and waits for whole frames, so a test can drive an app exactly like a person would.

## Supported terminals

Starling works in any terminal that speaks xterm, and takes advantage of what each one does best.

| Terminal | Pictures | Keys | Extras |
| --- | --- | --- | --- |
| [Mutation](https://github.com/lostintangent/mutation) | kitty graphics | kitty keyboard | Synchronized frames, progress, notifications, pointer shapes from Thrush 0.16, and the same character widths as Starling |
| Ghostty | kitty graphics | kitty keyboard | Synchronized frames, progress, notifications, pointer shapes |
| kitty | kitty graphics | kitty keyboard | Synchronized frames, notifications, pointer shapes |
| iTerm2 | kitty graphics from 3.7.10, inline images before | kitty keyboard | Synchronized frames, progress, notifications, pointer shapes from 3.7 |
| WezTerm | Inline images | kitty keyboard where configured | Synchronized frames, notifications |
| VS Code | Inline images with its image addon, half blocks otherwise | Legacy | Synchronized frames |
| Terminal.app | Half blocks | Legacy | |
| tmux | Whatever the terminal outside it draws | Legacy | Synchronized frames, and the outside terminal's extras |

## Benchmarks

`swift run -c release StarlingBench` measures what a frame costs in 1.4 s, and `--quick` takes 30 samples of each rather than 200, for a look while you edit. These numbers are the 99th percentile on an M1 Max.

| Measure | Result |
| --- | --- |
| Build and diff a full 200 × 60 frame that scrolled | 0.21 ms, 6.8 KB written |
| The same, where the terminal scrolls a band | 0.18 ms, 94 bytes written |
| Scroll a transcript of 5,000 messages by a line | 0.34 ms |
| Lay out and draw a 200 × 60 screen of views whole | 0.46 ms |
| Evaluate every view on that screen again | 0.88 ms |
| Measure and wrap 1,000 characters of English, Japanese or emoji | 14, 47 or 150 µs |
| A frame where nothing changed | Under 1 µs, nothing written |
| Idle | Zero frames |

[How Starling works](docs/starling.md) covers the loop, the renderer, the probe and every terminal's quirks in depth.

## Why Starling?

Starling is part of a little family of terminal projects, alongside [Thrush](https://github.com/lostintangent/thrush), a terminal emulator for Swift and web apps, and [Mutation](https://github.com/lostintangent/mutation), the Mac terminal built on it. They're all named for birds, as a nod to the language they're written in: Swift.

Starlings also happen to fit a TUI framework rather well. Their feathers are iridescent, shimmering violet and green in the light, a lot like the colors of a good terminal app. And they fly in murmurations, thousands of birds wheeling through the sky as one shape, which is what it looks like when a few thousand cells redraw in perfect step.
