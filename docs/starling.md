# How Starling works

**Starling turns state into bytes and bytes into events, and does nothing in between.** A terminal is a grid of cells that two byte streams reach: bytes in say what the person did, and bytes out say what to draw. Starling makes those streams feel like a modern UI toolkit, with SwiftUI's vocabulary where it fits (views, stacks, modifiers, `@Environment`, Observation) and none of its machinery, and it spends nothing while nothing changes. It imports only the system's own libraries: Observation, Dispatch, Synchronization, Foundation and, for pictures, ImageIO and CoreGraphics. [`toy`](https://github.com/lostintangent/toy-box-cli) is the app it was built for, and the examples here are drawn from it.

## The loop

Every frame is one trip around this loop, and nothing runs between trips.

```text
  bytes in ──► Input ──► Event ──► the app's models change ──► Observation invalidates the views that read them
                                                                              │
  bytes out ◄── Renderer ◄── Buffer ◄── draw ◄── lay out ◄── evaluate ◄──────┘
       ▲                                                        ▲
  Terminal and its Capabilities, asked once at launch      Motion's clock ticks only while something moves
```

1. **The terminal** reads bytes on a queue of its own, and **Input** decodes them into events: a key, the mouse, a paste, focus, a resize, the terminal's colors. Replies to Starling's own queries are decoded there too, and never reach the app.
2. **The frame loop**, on the main actor, routes each event, and the app's `@Observable` models change.
3. **Observation** marks each view whose `body` read what changed, and only those evaluate again.
4. **Layout** sizes and places what moved, in whole cells.
5. Views **draw** into the **buffer**, a grid of cells.
6. **The renderer** compares the buffer with what the terminal shows and writes the difference, in one write.

| Folder | What it holds |
| --- | --- |
| `App.swift` | The `App` protocol and the frame loop: events in, one frame out, the terminal given back on exit |
| `Terminal/` | The device: raw mode, signals, the probe and its `Capabilities`, tmux, the clipboard, and handing the terminal to another program |
| `Input/` | Bytes in: `Event`, `Key`, `Mouse`, and the decoder |
| `Text/` | Character widths, wrapping, and matching what's typed |
| `Rendering/` | The `Buffer` of cells, `Style`, `Color`, geometry, and the `Renderer` |
| `Images/` | Pictures through kitty's graphics, iTerm2's inline images or half blocks |
| `Layout/` | What only arranges: stacks, frames, padding, overlays, drawers, dims and popovers |
| `Views/` | `View`, the node tree, the environment, focus, the views that show something, and forms |
| `Motion/` | The clock's views: `TimelineView`, `ProgressView` and the shimmer |

`StarlingTesting` holds the test terminal, the test host and the pseudo-terminal. An app sees `App`, views and their modifiers, the environment and the values they take, while the buffer, the renderer and the terminal are Starling's own, shared only with its test kit and benchmarks.

## Views

A view is a value: `Text`, an `HStack`, or a struct whose `body` makes others. Starling keeps a **node** for each view it has evaluated, which holds the view, its children, its frame, its cached sizes and a registration with Observation for what its `body` read. Nodes are internal. They're the one concept SwiftUI hides that a framework has to have. Starling's own views are primitives, which size, place and draw themselves, and most are modifiers, which wrap one view and take its size, as padding, a frame or a style does.

**Only what changed evaluates.** A change to something a `body` read invalidates that node, from whatever thread made it, and wakes the loop. The next frame evaluates the invalid nodes, shallowest first, and reconciles each one's children by identity, by position, branch, a `ForEach`'s id or `.id`, which gives a view a new node with fresh state when its id changes. A child whose view is `Equatable` and equal to the last skips its subtree, and every container and modifier is `Equatable` when what it holds is. A stack or a modifier reads nothing itself, so it evaluates without registering with Observation unless it gathers a `ForEach`'s rows, which may read state. Layout can change what a view reads, as a list settles where it's scrolled, so an update takes up to four passes to settle within one frame.

**Layout is SwiftUI's.** A parent proposes a size, a `ProposedViewSize` whose width or height can be open, and the child answers with `sizeThatFits`. Then the parent places it with `placeSubviews`. Everything is in whole cells. A node whose content changed keeps the sizes it had: if every old proposal gives the same size, it's placed again in its own frame, and otherwise its parent asks the same of itself, and so on up. So a change lays out only as far as the nearest ancestor whose size holds, such as a pane of a fixed width, and a key typed in a composer places only the composer's column again. Every change in a frame measures its way up before anything's placed, so a view whose parent compares equal and isn't evaluated again still moves what's around it when it grows in the same frame as an ancestor changes. A stack gives spacers what's left last.

**Popovers float.** A popover's panel opens on its anchor's top or bottom, its leading edge on the anchor's, or on its leading or trailing side, its top on the anchor's and moved up only as far as it needs to fit. It moves to the opposite side when its own has too little room and that one has more, and above or below, when it's taller than its side even offered only that room, it moves over its anchor as far as it needs to stay whole. It fits in the screen less what each `safeAreaInset` around its anchor takes, so a menu opened from a list stays above a status bar, and when an inset grows, the panels inside it are placed again though their anchors haven't moved. With `presentsOnHover`, the pointer resting half a second on the anchor sets the popover's binding, and once it has been off the anchor and the panel for 0.3 s, so it can cross between them, clears it. The tree follows the pointer against their frames itself, whatever lights, and wakes for those moments on its own clock. Only the pointer moving counts, not a key or the window losing focus. The pointer closes only what it opened, so a panel the app opened, a click landed in, or that has the keyboard stays until the app closes it, and one closed under the pointer waits for it to leave and come back. Rows whose bindings share one value show one panel among them.

**Damage, not frames.** Each node that moved or drew differently damages its rectangle. The tree fills each damaged rectangle blank and draws every node that crosses it, clipped to its parent, then draws floating nodes such as a popover's panel on top. Damage rectangles merge only past 64.

**Focus and keys.** `Focus<Value>` is an observable value, and `.focused(focus, equals:)` marks a view that can take the keyboard. The innermost focused view has it, and one inside another focus's view, as a form's row is inside the form an app focuses, has it only while that view does. A key goes to the focused view, first down to the controls inside it, its `TextEditor`s and `List`s in order, or else through the views it wraps one inside another, outermost first, so a handler between `.focused` and a control sees a key before the control does, then up through its ancestors until one handles it. The mouse goes to the topmost view under it that draws something or takes the mouse over its frame, as a list does, floating ones first, then to its ancestors. Empty space in a stack, around a spacer or in padding lets it through to what's beneath, as in SwiftUI. A click on a control first gives it the keyboard, as a click on a field does in SwiftUI: every `.focused` around it takes its value. A click anywhere else leaves the keyboard where it is. A `TextEditor` puts its cursor at the cell clicked, at the end of the line when the click is past it, and at the end of the text when it's below the last line. A `.popover` bound to a `Binding<Bool>` closes when a press lands outside it and its anchor, as a menu does, and that press goes on only to a text field or to the anchor of another bound popover the pointer doesn't open, so a click on another chip switches to its panel, while one on a row the pointer opens a popover on only closes it. One that opens on hover is a glance, so the press that closes it goes on wherever it lands. A popover shown by a plain `Bool`, as a mention menu follows the caret, leaves the press alone. **A `.contextMenu`** opens on a right-click, its top on the row under the pointer and its left edge in the pointer's column, or its bottom on the row over it where there's no room under, moved left only as far as it needs to and kept within the safe area. Bound with `isPresented:`, the app opens it too, under the part of its view that shows, `indent` columns in, or over it where there's more room there, and a right-click sets the binding. Its items are `Button`s with text labels, each with its `.keyboardShortcut` in bold before its title and a `.destructive` one in `.menuColors`' red, and `Divider`s, lines the pointer, a click and the arrows pass over. A right-click selects nothing until the pointer moves onto an item or ↓ selects the first and ↑ the last, and the app's opening starts on the first. While a menu is open it has the keyboard, but ⌃C, which closes it and goes on, the wheel waits, and the pointer opens no popover, as on the Mac: those it opened close, and the one it rests on waits for it to leave and come back. A press on it is its own, without moving the keyboard or closing a popover it's in, and a release over an item chooses it, so a press, a drag and a release choose in one go, but the right-click's own release where it opened doesn't. Choosing closes it before the item runs. A press outside closes it, and a left-click goes on only where it would past a popover, while a right-click goes on to open the menu it lands on. A click on a `Picker`'s well opens its menu, and a click on an option chooses it. What a drawer or `.dimmed` dims takes no clicks of its own. A click there sets the drawer's binding false or calls `onTap`, and when it lands on a `TextEditor`, the editor takes the click too, so one click puts you there. Without `onTap`, as under a form that stays until it's done, the click does nothing. A drag that starts on a view with `.gesture(DragGesture())` keeps the mouse there until the button comes up, wherever the pointer goes, as a pane's edge does. **Hover** comes with the views that take clicks, as on the Mac: a `List`'s rows, except those `.selectionDisabled` keeps from being chosen, and a `Button`, a drag handle or whatever `.onTapGesture` makes tappable light under the pointer, once `.hoverHighlight(_:)` says how far the fill mixes the surface under them toward the ink. `.hoverEffectDisabled()` keeps a view from lighting, `.onHover` follows the pointer anywhere, and `foregroundStyle(_:hovered:)` brightens a quiet control while it's lit, or colors a pane's edge to show it can be dragged. The lit view fills its whole frame beneath what it draws, so what it fills itself, as a selected row does, shows over it. It shows only with 256 colors or more. Hover changes only when the pointer crosses onto another view, so moving within one draws nothing. A key, the window losing focus, which stands for the pointer leaving it since terminals don't say, and a resize unlight it, and after the wheel, what scrolled under the pointer lights. Each input first brings the views up to date with what the input before it changed, so a key that opens a field and moves focus there sends the keys after it, in the same read, to that field.

**The environment** holds what Starling knows about where the views run: the terminal's colors and light or dark, focus, reduced motion, the size, the capabilities and a cell's pixels, and the actions `quit`, `quitKeepingScreen` and `runInTerminal`, each a closure the view calls. `Clipboard.copy` writes to the clipboard of the person at the terminal from anywhere, a model included, as a Mac app's code writes to `NSPasteboard`. `@Environment` reads it in a `body`, tracked like anything else, and a value read later, as an action in a key's handler is, comes from the tree the view was made in. It's the terminal's alone: an app hands its own models to its views as values. `.onChange(of:initial:_:)` runs an action when a value a view was given changes, once the frame that saw it is up to date, so what it changes draws next. `.task` runs async work while a view is shown, from once the frame that first shows it is written until the view goes, so work it starts, such as connecting, never holds up that frame. `.task(id:)` runs it again whenever the id changes, cancelling the last. The environment's `clock` is the one the tree's time comes from, so a task that waits for a moment, as for the keyboard's cursor to rest on a row, sleeps on it, and its sleep starts where it's called, before the task first suspends.

The views that show something are `Text`, styled runs where a modifier on the whole fills in only what a piece hasn't set, `Table`, rows of text in light lines, `TextEditor`, a field that edits the app's own text through a `Binding`, as a terminal person expects, and as a Mac person does, selecting with Shift on `.textSelectionColor` or in inverse, and copying and cutting with ⌘C and ⌘X where they arrive, and grows within `.lineLimit(1...6)` before it scrolls, `List`, which builds only the rows in view and springs to where it's scrolled, pages with Page Up, Page Down and Space when it has rows out of view, and with a selection, a `ForEach` row's id or another row's `.tag`, steps it through the rows `.selectionDisabled` doesn't keep it from, with ↑, ↓, j, k and the page keys, keeping it in view, `Viewport`, which places rows that an app's own model positions, `Canvas` for drawing by hand, `Image` and `ProgressView`.

**Forms** are SwiftUI's. A `Form` puts each row's label in a column as wide as the longest, plus two, beside its control, counting labels it's given for rows it shows only sometimes, so the controls don't move when those come. A `TextField`, one line, or with a vertical axis, lines that grow, is a row of its own, labeled with its title. A `LabeledContent` makes a row around any control, and its content after the control, such as a note on what's wrong, sits under it. One without a label is a note under all the controls. A `Picker` is a row of its own too, of `Text` options marked with `.tag`, which ← and → step through and whose menu narrows and ranks them as you type, with `TextMatch`. The focused row shows the tint's `▌` and its label in ink, ⇥ and ⇧⇥ move through the rows `.focused` marks, ↑ and ↓ too from a picker, and a click focuses a row. The controls draw with what the app sets once: `.tint`, the quieter ink of `.foregroundStyle(_:_:)`'s second level, and `.menuColors`.

## Frames

**A frame is one write.** The loop wakes for an event, a change or the clock. It first yields to work already queued on the main actor, so a store's change and the model that follows it a hop later share a frame. Then it routes every event that arrived, brings the tree up to date, renders, and writes once.

**Input runs on the performance cores.** The terminal's reader runs at user-interactive QoS, and a wake that brings a person's key, click, paste or resize raises the main thread to it too, as a GUI app's main thread runs, until half a second after the last input. On a busy Mac, macOS then keeps a scroll and the frames that follow it off the efficiency cores. Motion that runs alone, as a shimmer does, runs at the thread's own QoS, so it costs no more energy.

**Frames are paced.** What the terminal reports, a key above all, draws at once, and so does time's motion. Changes the app made draw from a budget: three frames at once after a quiet moment, refilling at 120 a second. A status that arrives on two streams a few milliseconds apart draws without waiting, a steady stream of events waits 8 ms at most, and a burst of thousands costs at most 120 frames a second.

**One clock.** Every motion reads the tree's time, so every spinner turns in step. A view that moves asks for the next frame, or a `TimelineView` names its next deadline, and the loop keeps one timer, for the soonest. With nothing moving, there's no timer and no frame. Motion pauses while the terminal's window isn't focused and under reduced motion, and a paused motion shows where it ends.

## The renderer

**The buffer** is a flat array of cells, each a glyph and a style as two 32-bit numbers. Styles, and characters of more than one scalar, are interned in tables the buffer keeps, so comparing two cells is comparing two integers, and drawing allocates nothing per cell. Once a table has doubled since it was last compacted, and holds at least 4,096, the buffer interns afresh only what it shows, so colors that change every frame don't grow it without end, and a screen that needs thousands isn't compacted every frame. Each row the views drew on is marked, and a frame compares only those rows.

**The diff** walks each marked row and writes only the cells that differ from what the terminal shows, which the renderer keeps as a second array:

- A run of blanks is erased with ECH, or EL at a row's end, rather than written.
- A gap of three unchanged cells or fewer is written again when that's shorter than moving the cursor.
- Each style's SGR sequence is built once and reused. A color is brought down to what the terminal draws: truecolor, 256 colors, 16 or none.
- After a character whose width terminals disagree on, such as an emoji, the cursor moves explicitly, so a terminal that draws ❤️ one column wide can't shift the rest of its line.
- A link is OSC 8, closed at the end of every frame so nothing written later joins it.
- The cursor is the terminal's own, placed and shaped with DECSCUSR: a blinking bar in a field, steady under reduced motion.
- Every frame sits inside synchronized output, mode 2026, where the terminal has it, so it never tears. Elsewhere the cursor hides while the frame draws.

**A band that moved scrolls.** When rows moved up or down together, as a transcript following its newest message does, the renderer finds the move by hashing each row's changed columns, takes the longest run of rows that each show what the terminal shows a few rows away, and scrolls the terminal's copy of it, so the frame writes only the rows that came into view. It scrolls with a line feed at the bottom of a DECSTBM region or a reverse index at its top, as every terminal since the VT100 does. Where the terminal answers DECRQM for mode 69, the band is only the changed columns, inside DECSLRM's left and right margins, so a transcript between docked panes scrolls without dragging them along. Elsewhere a band has to span the screen. It scrolls only when that writes fewer cells than drawing the band again. A transcript scrolling a line on a 200-by-60 screen writes about a hundred bytes rather than seven thousand.

**Beside the cells**, the renderer writes what the views on screen set: the tab's title with OSC 2, the progress indicator with OSC 9;4, desktop notifications, and the mouse pointer's shape with OSC 22, as `.pointerStyle(.columnResize)` asks over a pane's edge. Ghostty, kitty and Thrush read the shape's CSS name and iTerm2 from 3.7 its X11 name, and an empty name puts back the terminal's own, as leaving does. Thrush names no version, so a Mutation on a Thrush before 0.16 is sent the shape too, and passes over it without drawing anything. No other terminal is sent one, nor tmux, which would keep it over its other panes. Their words come from a server, so each goes on one line, with its line breaks and controls as spaces and without the marks that reorder text.

## The terminal

`App.run(make:)` makes the app, takes over the terminal, and gives it back however the app ends. With `opensEarly`, the terminal opens off the main actor while the app is made, which hides the probe's round trip behind that work, and an app that can't be made throws with the terminal as it was, so the shell shows why. Opening the terminal finds the device by its path, since macOS can't watch `/dev/tty` itself, enters raw mode and the alternate screen, saves the title, hides the cursor and turns off autowrap, so writing the last cell never scrolls. Then it probes.

**The probe** is one burst of queries that ends in DA1, which every terminal answers, so its answer marks the end of the others. A terminal that answers nothing is given up on after 500 ms. The answers make `Capabilities`, an immutable value, and the terminal's readings, its colors, light or dark and a cell's pixels, which seed the environment and change there as the terminal reports them:

| Query | What it learns |
| --- | --- |
| DECRQM for modes 69, 2026, 2031 and 2048 | Left and right margins, synchronized output, color scheme reports and in-band resizes |
| `CSI ? u` | The kitty keyboard protocol, which tells Shift+Enter from Enter |
| kitty's graphics query with a one-pixel PNG, then its feature query for `U=1` | Whether images draw with Unicode placeholders |
| XTVERSION | The terminal's name and version, or else `TERM_PROGRAM` |
| OSC 10 and 11, and `CSI ? 996 n` | Its foreground and background, which decide light or dark, and its scheme |
| `CSI 16 t` | A cell's size in pixels, which a resize reports again |

Then Starling turns on the mouse in SGR's encoding, every move included, bracketed paste, focus reports, and the kitty keyboard protocol, color scheme reports and in-band resizes where the terminal has them. It asks for the terminal's colors again whenever the window regains focus or switches schemes.

**What each terminal gets:**

| Terminal | Frames | Keys | Images | Progress and notifications |
| --- | --- | --- | --- | --- |
| Ghostty | Synchronized | kitty | kitty placeholders | Progress, OSC 777 |
| kitty | Synchronized | kitty | kitty placeholders, by the feature query | OSC 99 |
| iTerm2 3.7.10 and later | Synchronized | kitty | kitty placeholders, by the feature query | Progress, OSC 9 |
| iTerm2 before 3.7.10 | Synchronized | kitty | Inline images | Progress from 3.7, OSC 9 |
| WezTerm | Synchronized | kitty where it's configured | Inline images | OSC 777 |
| Thrush, in Mutation | Synchronized | kitty | kitty placeholders, by the feature query | Progress, OSC 777 |
| VS Code | Synchronized | Legacy | Inline images when its image addon is on, otherwise half blocks | None |
| Terminal.app | The cursor hides while it draws | Legacy | Half blocks | None |
| tmux 3.8 | Synchronized | Legacy | kitty placeholders when the terminal outside draws them | The terminal outside's, through passthrough |

Every terminal takes the title. A band scrolls within margins in a terminal that answers mode 69, as Ghostty does, and across the full width everywhere else. Without the kitty keyboard protocol, Alt+Enter stands in for Shift+Enter. ⌘ with the arrows reaches an app only where the terminal keeps none of them: Ghostty sends ⌘← and ⌘→ as ⌃A and ⌃E and ⇧⌘← and ⇧⌘→ with ⌘ as the eighth modifier, kitty sends ⌘← and ⌘→ that way, and iTerm2, which takes them for its tabs, and Mutation send none. ⌘↑ and ⌘↓ scroll or jump in all of them, so ⌃Home and ⌃End stand in for them. Ghostty sends ⌘C while it has nothing of its own selected, and ⌘X always. Without focus reports, nothing is posted as a notification, since Starling can't tell you're away.

**Inside tmux**, tmux answers the probe itself and keeps the outer terminal's answers to queries passed through it, so Starling asks tmux instead: `tmux display-message` gives the client's terminal, its features, the pane's `allow-passthrough`, and tmux's `prefix` and `prefix2` as keys, which the app sees only pressed twice, so it can show them that way. Images and notifications reach the terminal outside through passthrough when that terminal is Ghostty or kitty, tmux gives it RGB, and passthrough is `all`, since with `on` tmux drops what a hidden pane sends. Starling asks again on each resize, focus-in and resume, since a client on another terminal taking over does one of those, and a change arrives as a `.capabilities` event that draws everything again.

**Leaving** writes one sequence that undoes every mode Starling set, starting with CAN to end any sequence a crash cut short, and puts back the terminal's own settings. A signal handler can reach it, so the terminal comes back however the app exits, a crash included. SIGTERM, and SIGHUP as a closing window sends it, end the run instead, as quitting does, so `App.run` returns and the app can save what it holds. If the app hasn't ended a second later, as when its main actor is stuck, the terminal goes back and the process ends as the signal would have ended it. `quitKeepingScreen` puts back all but the alternate screen, its saved title and the hidden cursor, so an app that execs its next version once `App.run` returns hands that version its last frame. `STARLING_KEPT_SCREEN` tells the next Starling app to take the screen over as it is, rather than enter it again, so the shell never shows between them and one leaving puts back the shell's screen and title. ⌃Z puts the terminal back, stops, and takes it over again when the shell continues the app, which then draws whole.

**Handing the terminal over.** `runInTerminal` gives the terminal to another program, such as `$EDITOR`. The reader stops reading, the modes and raw mode go, and ⌃C and ⌃\ reach only the program, as a shell waiting on one does. The program starts with every signal at its default and only the terminal open. A stop inside it stops the app too, and the app takes the terminal back only once the program exits. The clipboard works the same way beside the terminal: `Clipboard.copy` uses `pbcopy` on your own Mac, OSC 52 over SSH, and `tmux load-buffer -w` through tmux over SSH.

## Text

**Widths** come from a table generated to Thrush's rules, Unicode 11 widths with the emoji from U+1F000 to U+1FFFF wide, so an app and the terminal it most often runs in, [Mutation](https://github.com/lostintangent/mutation), agree on every cell. A character of several scalars is one cluster, as terminals with grapheme clustering place it. Wrapping breaks at spaces, keeps a wide character whole, and caches a text's lines by its node's version and width.

**Styled text** joins with `+`, or by interpolating one `Text` in another, each piece keeping its own styles, so an app draws Markdown, highlighted code or a match's letters from its own parsing without Starling knowing their rules. A `Table` draws rows of text in light lines.

## Images

A `TerminalImage` is PNG bytes made for a box of cells at the terminal's cell size, with its transparency. The `Image` view draws it the best way the terminal has:

- **kitty's Unicode placeholders**, where the terminal draws them. The image goes once, before the first frame that shows it, and its cells are ordinary text, U+10EEEE with a diacritic for the row and the column and the image's 24-bit id in their ink, so an image scrolls, clips and diffs like text. Under `.opacity` or a dim it shows the variant the app makes for that opacity, since a terminal can't mix an image's colors.
- **iTerm2's inline images**, where those are spoken and placeholders aren't. The view still draws placeholder cells, and the renderer draws the part of the image they show over them, cropped with CoreGraphics when it's clipped.
- **Half blocks** everywhere else: each cell two pixels, the top in its ink under `▀` and the bottom in its fill, decoded and scaled once with ImageIO.

**A budget.** Terminals keep what they're sent, up to a quota, and then evict images whether a cell shows them or not. Starling counts four bytes for each decoded pixel it has sent, and past 32 MiB it deletes the images no cell shows, those drawn longest ago first, and sends any of them again on the frame that shows it. An id runs from 1 to 16,777,215 and starts again, since a placeholder's ink carries 24 bits.

## Motion

| Moment | View | How it moves |
| --- | --- | --- |
| Working | `ProgressView()` | Ten braille frames, 150 ms each, every spinner in step. `⋯` under reduced motion |
| A status | `.shimmer(_:)` | A highlight five cells wide sweeps along the text, a cell every 50 ms |
| Scrolling | `List` with a `ScrollPosition` | A critically damped spring in whole rows, which a new input retargets |
| A drawer | `.drawer(isPresented:edge:width:)` | Slides in over 180 ms and out over 140 ms, dimming what's under it to 45% |
| A panel's dim | `.dimmed(_:onTap:)` | Dims the view under a palette or a form to 45% over 120 ms, its images in one step |
| Anything on a schedule | `TimelineView` | Every frame, every interval, every minute on the wall clock, or at given moments, such as a second after something began |

Each one shows where it ends under reduced motion and while motion is paused.

## Testing

**`TestTerminal`** reads back everything the renderer writes: text and its widths, cursor moves, erasing, scrolling within margins, SGR, links, the title and its stack, progress, notifications, the pointer's shape, and the modes. It follows what tmux writes too, its character sets among them, so a workflow can run `toy` inside tmux. So a test renders a buffer or a view at any size and compares cells, and `svg()` draws what it shows for a person to look at.

**`TestHost`** runs views through the real tree into a test terminal, with typing, pasting, clicks, resizes, focus, a cell size, and a test clock that starts at whatever wall-clock time a test gives it. `point(of:)` finds where text shows, to click it or check its style. `advance(by:)` draws each frame the loop would, paced the same way, and `frames` counts them. It moves the views' clock too, and `await wait(for:)` moves it for an app whose tasks sleep on that clock, letting each run at its moment, while `await settle()` lets what tasks have waiting run. It stands in for the clipboard and for a program the terminal is handed to. `screen` and `svg()` bring the terminal up to date first, while `terminal` is what last drew. The terminal takes each frame's cells and cursor from the buffer, only the rows drawn on since, and its title, progress and notifications from the renderer, which skips writing and parsing bytes that the property test below proves show the same, and takes about an eighth off `toy`'s tests. A test of what only bytes carry, the modes, the cursor's shape and `bytesRead`, passes `rendersBytes: true`, and a terminal that draws pictures always gets bytes.

**`PseudoTerminal`** runs a real program in a pseudo-terminal of its own, with the terminal as its controlling terminal, answers its probe as the terminal it plays, reads whole frames into a test terminal, types keys and sends signals, and gives a program's exit status as a shell reports it. A test waiting for the screen to show something is woken by what the program writes, not by a timer, so workflow tests and benchmarks drive `toy` as a person would, and Starling's tests run `StarlingFixture`, a Starling app of their own, to see how a run ends.

**A property test** draws random changes, with bands that scroll and image placeholders among them, at random sizes with and without margins, and checks after every frame that the diff applied to a test terminal looks exactly like a full redraw, and like a test terminal that took the same buffer's cells directly. Another changes a screen's models at random, a few parts a frame, and checks that each frame, laid out only as far as its changes reach, draws text and styles exactly as a tree built fresh for the same models does, which catches a size cached past a change inside a view that compares equal. `svg()` draws a run of cells that look alike as one, whatever style a blank's bytes left on it, so a snapshot is the same whichever way its cells arrived.

## Benchmarks

StarlingBench measures what a frame costs on release builds: widths, wrapping, building and diffing a full 200-by-60 frame, the same frame scrolling a band, a frame drawn whole, a shimmer's frame, an unchanged frame, laying out and drawing a screen of views after a resize, scrolling a viewport over 5,000 messages by a line, as `toy`'s transcript scrolls, evaluating every view again, and turning a screen of spinners. Each measure judges the 99th percentile of the thread's CPU time, with the wall clock beside it, against a bar where one is set, and reports the bytes a frame writes. [The README](../README.md#benchmarks) keeps today's numbers.
