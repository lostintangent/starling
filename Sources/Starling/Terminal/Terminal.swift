import Darwin
import Dispatch
import Foundation
import Synchronization

/// How long a signal gives the app to end before the terminal goes back and the process ends anyway: a second, which
/// a test's app shortens.
package nonisolated(unsafe) var endingGrace = Duration.seconds(1)

/// The terminal Starling draws into and reads from: the process's controlling terminal, taken over in raw mode on
/// the alternate screen with the best modes it has, and put back exactly as it was however the app exits, crashes
/// included.
final class Terminal: Sendable {
    /// What the probe at launch found: what the terminal can do, and its colors, which seed the environment.
    let probe: Probe
    /// Keys, the mouse, paste, focus, resizes and the rest, in the order they happen. It finishes when the terminal
    /// goes away or closes.
    let events: AsyncStream<Event>

    private let reader: Reader
    private let output: TerminalOutput
    /// The terminal device's path, for a program the terminal is handed to.
    private let path: String
    private let environment: [String: String]
    /// What undoes the app's modes but keeps its screen, for a program that takes it over.
    private let handOff: [UInt8]

    /// The terminal's size in cells.
    var size: Size { reader.size }

    /// A cell's size in pixels, as the terminal last reported it with its size, or as the probe found it. The size
    /// the terminal reports with its window comes first, since it's in device pixels everywhere, while iTerm2
    /// answers `CSI 16 t` in points.
    var cellPixels: Size? { reader.cellPixels ?? probe.cellPixels }

    /// Takes over the terminal the process runs in. It enters raw mode and the alternate screen, probes what the
    /// terminal can do, and turns on the mouse, bracketed paste and focus reports, and the kitty keyboard protocol,
    /// in-band resizes and color scheme reports where the terminal has them.
    static func open(environment: [String: String]) async throws(TerminalError)
        -> Terminal {
        guard let path = devicePath() else { throw .notATerminal }
        // A screen an app kept for this one is taken over as it is, and the programs this one starts don't inherit it.
        // The mark is the process's own, whatever environment the app passes.
        let isKept = getenv(keptScreen) != nil
        if isKept { unsetenv(keptScreen) }
        let input = Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOCTTY)
        let descriptor = Darwin.open(path, O_WRONLY | O_CLOEXEC | O_NOCTTY)
        do throws(TerminalError) {
            guard input >= 0, descriptor >= 0 else { throw .notATerminal }
            // Until the probe says which modes the terminal has, leaving undoes every mode any terminal might have.
            try RawMode.enter(descriptor, leave: leaveSequence(for: nil))
        } catch {
            for file in [input, descriptor] where file >= 0 { Darwin.close(file) }
            throw error
        }
        let output = TerminalOutput(descriptor)
        let reader = Reader(input: input, output: output)
        output.write((isKept ? keptScreenModes : enterScreen) + Probe.query)
        let replies = await reader.probe(timeoutMilliseconds: 500)
        let probe = Probe(replies: replies.replies, colorScheme: replies.colorScheme, environment: environment)
        RawMode.setLeave(leaveSequence(for: probe.capabilities))
        let modes = enterModes(for: probe.capabilities)
        output.write(modes)
        reader.start(reentering: enterScreen + modes, capabilities: probe.capabilities, environment: environment)
        return Terminal(probe: probe, reader: reader, output: output, path: path, environment: environment)
    }

    private init(probe: Probe, reader: Reader, output: TerminalOutput, path: String, environment: [String: String]) {
        self.probe = probe
        self.reader = reader
        self.output = output
        self.path = path
        self.environment = environment
        handOff = Self.leaveSequence(for: probe.capabilities, keepingScreen: true)
        events = reader.events
    }

    /// Hands the terminal to a program, such as an editor, and takes it back once the program exits. Until then the
    /// app's modes and raw mode are gone, the program has the keys, and ⌃C and ⌃\ reach only the program, as a shell
    /// does it. Then `events` delivers `.resume`, so every view draws again. It returns the program's exit status, or
    /// nil when the program couldn't start.
    func run(_ arguments: [String]) async -> Int32? {
        guard !arguments.isEmpty else { return nil }
        reader.pause()
        RawMode.restore()
        Signals.ignoreInterrupts(true)
        let path = path
        let status = await withCheckedContinuation { (done: CheckedContinuation<Int32?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(returning: Self.spawn(arguments, on: path))
            }
        }
        Signals.ignoreInterrupts(false)
        reader.resume()
        return status
    }

    /// Runs a program with the terminal at `path` as its input and output and nothing else of the app's open, with
    /// every signal as it would be from a shell, and waits for it to exit.
    private static func spawn(_ arguments: [String], on path: String) -> Int32? {
        var actions = posix_spawn_file_actions_t(bitPattern: 0)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, path, O_RDWR, 0)
        posix_spawn_file_actions_adddup2(&actions, STDIN_FILENO, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, STDIN_FILENO, STDERR_FILENO)
        var attributes = posix_spawnattr_t(bitPattern: 0)
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setflags(&attributes,
                                 Int16(POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT))
        let argv = arguments.map { strdup($0) } + [nil]
        defer { for pointer in argv { free(pointer) } }
        var process: pid_t = 0
        guard posix_spawnp(&process, arguments[0], &actions, &attributes, argv, environ) == 0 else { return nil }
        var status: Int32 = 0
        while waitpid(process, &status, 0) < 0, errno == EINTR {}
        // A program that exits on its own gives its exit code, and one a signal ends gives 128 and the signal, as a
        // shell reports it.
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : 128 + signal
    }

    /// Copies `text` to the clipboard of the person at the terminal, on their own Mac or over SSH, without waiting.
    func copy(_ text: String) {
        let (environment, output) = (environment, output)
        DispatchQueue.global(qos: .userInitiated).async {
            Clipboard.copy(text, environment: environment) { output.write($0) }
        }
    }

    /// Writes bytes to the terminal in one go, such as a frame from a renderer.
    func write(_ bytes: [UInt8]) {
        output.write(bytes)
    }

    /// Hands the terminal back to the shell and stops the app, as ⌃Z does elsewhere. When the shell continues the
    /// app, the terminal is taken over again and `events` delivers `.resume`.
    func suspend() {
        kill(0, SIGTSTP)
    }

    /// Puts the terminal back as it was, finishes `events`, and closes the terminal's files. Keeping the screen, it
    /// puts back all but the screen, the title saved for it and the hidden cursor, and marks the environment so the
    /// Starling app run next takes that screen over.
    func close(keepingScreen: Bool = false) {
        reader.stop()
        if keepingScreen {
            RawMode.restore(writing: handOff)
            setenv(Self.keptScreen, "1", 1)
        } else {
            RawMode.restore()
        }
        output.close()
    }

    /// The environment variable that marks a screen kept for the next Starling app.
    private static let keptScreen = "STARLING_KEPT_SCREEN"

    // MARK: Modes

    /// The alternate screen, the title saved to be put back, a hidden cursor, and no autowrap, so writing the last
    /// cell never scrolls.
    private static let enterScreen: [UInt8] = Array("\u{1b}[?1049h\u{1b}[22;0t\u{1b}[?25l\u{1b}[?7l".utf8)

    /// What taking over a kept screen sets: the alternate screen and its title are already there.
    private static let keptScreenModes: [UInt8] = Array("\u{1b}[?25l\u{1b}[?7l".utf8)

    /// The mouse's buttons, drags and every move in SGR's encoding, bracketed paste, focus, and the modes the
    /// terminal has.
    private static func enterModes(for capabilities: Capabilities) -> [UInt8] {
        var text = "\u{1b}[?1000h\u{1b}[?1003h\u{1b}[?1006h\u{1b}[?2004h\u{1b}[?1004h"
        // The kitty keyboard protocol's first flag tells apart keys the legacy encodings share, such as Esc.
        if capabilities.kittyKeyboard { text += "\u{1b}[>1u" }
        if capabilities.colorSchemeReports { text += "\u{1b}[?2031h" }
        if capabilities.inBandResize { text += "\u{1b}[?2048h" }
        return Array(text.utf8)
    }

    /// What undoes the modes `capabilities` turns on, or every mode any terminal might have when it's nil. A cancel
    /// first ends any sequence a crash cut short. Keeping the screen, it leaves the alternate screen, the title saved
    /// for it and the hidden cursor for the program that takes it over.
    private static func leaveSequence(for capabilities: Capabilities?, keepingScreen: Bool = false) -> [UInt8] {
        var text = "\u{18}\u{1b}[?2026l"
        if capabilities?.inBandResize ?? true { text += "\u{1b}[?2048l" }
        if capabilities?.colorSchemeReports ?? true { text += "\u{1b}[?2031l" }
        if capabilities?.kittyKeyboard ?? false { text += "\u{1b}[<u" }
        text += "\u{1b}[?1004l\u{1b}[?2004l\u{1b}[?1006l\u{1b}[?1003l\u{1b}[?1002l\u{1b}[?1000l"
        if capabilities?.progressReports ?? false { text += "\u{1b}]9;4;0\u{1b}\\" }
        if let names = capabilities?.pointerShapeNames { text += PointerStyle.sequence(nil, in: names) }
        // An empty title before the saved one comes back leaves the terminal's own where it keeps no saved title.
        text += "\u{1b}]8;;\u{1b}\\\u{1b}[0m\u{1b}[0 q\u{1b}[?7h"
        if !keepingScreen { text += "\u{1b}[?25h\u{1b}[?1049l\u{1b}]2;\u{1b}\\\u{1b}[23;0t" }
        return Array(text.utf8)
    }

    /// The path of the terminal the process runs in: its input's, output's or error's, or else the controlling
    /// terminal's. The device's own path matters, since macOS can't watch /dev/tty for input.
    private static func devicePath() -> String? {
        for descriptor in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] where isatty(descriptor) != 0 {
            if let path = path(of: descriptor) { return path }
        }
        let descriptor = Darwin.open("/dev/tty", O_RDONLY | O_NOCTTY)
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }
        return path(of: descriptor)
    }

    /// The path of the device a terminal file is open on, which the file knows. `ttyname` searches all of `/dev` for
    /// it, which takes milliseconds, so it's left for a file opened as `/dev/tty`, which names only that.
    private static func path(of descriptor: Int32) -> String? {
        let path = withUnsafeTemporaryAllocation(of: CChar.self, capacity: Int(MAXPATHLEN)) { buffer in
            guard let start = buffer.baseAddress, fcntl(descriptor, F_GETPATH, start) == 0 else { return String?.none }
            return String(cString: start)
        }
        if let path, path != "/dev/tty" { return path }
        return ttyname(descriptor).map { String(cString: $0) }
    }
}

/// Why a terminal can't be opened.
public enum TerminalError: LocalizedError, Hashable, Sendable {
    /// The process has no terminal, as when its input and output are both redirected.
    case notATerminal

    public var errorDescription: String? {
        switch self {
        case .notATerminal: "This app runs in a terminal, and its input and output aren't one."
        }
    }
}

/// Reads the terminal's input on a queue of its own: its bytes, the resizes SIGWINCH announces, and SIGCONT after a
/// stop. It decodes the bytes into events for the app and replies for the probe.
private final class Reader: @unchecked Sendable {
    typealias ProbeResult = (replies: [Reply], colorScheme: ColorScheme?)

    // Everything but `dimensions` is touched only on `queue`.
    let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    /// A person's input wakes it, so it runs at user-interactive QoS, which on a busy Mac keeps it off the
    /// efficiency cores. What it does per wake is small.
    private let queue = DispatchQueue(label: "Starling.Terminal.Reader", qos: .userInteractive)
    private let input: Int32
    private let output: TerminalOutput
    /// The terminal's size in cells, and a cell's in pixels where it says, as it last reported them.
    private let dimensions: Mutex<(cells: Size, cellPixels: Size?)>
    private var decoder = InputDecoder()
    private var sources: [any DispatchSourceProtocol] = []
    private var buffer = [UInt8](repeating: 0, count: 4096)
    private var inputs: [Input] = []
    /// What takes the terminal over again after a stop.
    private var reentering: [UInt8] = []
    /// The terminal's colors as it answers a query asked again, until DA1's answer ends it.
    private var requery: (foreground: Color?, background: Color?)?
    /// Counts the waits for more bytes after an Esc, so only the latest reads it as the key.
    private var escapeWait = 0
    /// The probe's replies so far, which the reader collects from the moment it starts until DA1's.
    private var probed: ProbeResult = ([], nil)
    private var isProbing = true
    private var probeWaiter: CheckedContinuation<ProbeResult, Never>?
    /// Whether the terminal is handed to another program, which reads its keys and handles its stops.
    private var isPaused = false
    /// Whether SIGTERM or SIGHUP asked the app to end.
    private var isEnding = false
    private let readSource: any DispatchSourceRead
    /// Inside tmux, the capabilities to describe the terminal tmux draws for with, and the environment to find tmux
    /// with. Asking tmux takes a while, so it happens on a queue of its own, where `tmuxClient` is touched.
    private var tmux: (capabilities: Capabilities, environment: [String: String])?
    private let tmuxQueue = DispatchQueue(label: "Starling.Terminal.Tmux")
    private let isAskingTmux = Atomic(false)
    private var tmuxClient: TmuxClient?

    init(input: Int32, output: TerminalOutput) {
        self.input = input
        self.output = output
        let measured = Self.measure(input)
        dimensions = Mutex((measured?.cells ?? Size(columns: 80, rows: 24), measured?.cellPixels))
        (events, continuation) = AsyncStream.makeStream(of: Event.self)
        readSource = DispatchSource.makeReadSource(fileDescriptor: input, queue: queue)
        readSource.setEventHandler { [unowned self] in readAvailable() }
        // The input closes once nothing reads it.
        readSource.setCancelHandler { Darwin.close(input) }
        readSource.resume()
        sources.append(readSource)
    }

    /// Stops reading the terminal while another program has it.
    func pause() {
        queue.sync {
            guard !isPaused else { return }
            isPaused = true
            readSource.suspend()
        }
    }

    /// Takes the terminal over again after another program had it, and asks the app to draw it all.
    func resume() {
        queue.sync {
            guard isPaused else { return }
            isPaused = false
            readSource.resume()
            continued()
        }
    }

    var size: Size { dimensions.withLock { $0.cells } }
    var cellPixels: Size? { dimensions.withLock { $0.cellPixels } }

    /// Waits for the probe's replies until DA1's, or until the timeout passes without it.
    func probe(timeoutMilliseconds: Int) async -> ProbeResult {
        await withCheckedContinuation { waiter in
            queue.async { [self] in
                guard isProbing else { return waiter.resume(returning: probed) }
                probeWaiter = waiter
                queue.asyncAfter(deadline: .now() + .milliseconds(timeoutMilliseconds)) { [self] in finishProbe() }
            }
        }
    }

    private func finishProbe() {
        guard isProbing else { return }
        isProbing = false
        probeWaiter?.resume(returning: probed)
        probeWaiter = nil
    }

    /// Starts delivering resizes, continuing after a stop, and SIGTERM and SIGHUP, once the terminal is taken over,
    /// and inside tmux, asks tmux about the terminal it draws for.
    func start(reentering: [UInt8], capabilities: Capabilities, environment: [String: String]) {
        queue.sync {
            self.reentering = reentering
            for signal in [SIGWINCH, SIGCONT, SIGTERM, SIGHUP] {
                let source = DispatchSource.makeSignalSource(signal: signal, queue: queue)
                source.setEventHandler { [unowned self] in
                    switch signal {
                    case SIGWINCH: resized()
                    case SIGCONT: continued()
                    default: ended(by: signal)
                    }
                }
                source.resume()
                sources.append(source)
            }
            Signals.deferTerminations(true)
            if environment["TMUX"] != nil { tmux = (capabilities, environment) }
            askTmux()
        }
    }

    /// Asks the app to end. If it hasn't ended `endingGrace` later, as when its main actor is stuck, the terminal goes
    /// back and the process ends as the signal would have ended it.
    private func ended(by signal: Int32) {
        continuation.yield(.terminate)
        guard !isEnding else { return }
        isEnding = true
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(Int(endingGrace / .milliseconds(1)))) {
            RawMode.restore()
            Darwin.signal(signal, SIG_DFL)
            kill(getpid(), signal)
        }
    }

    /// Asks tmux which terminal it draws for, and delivers the capabilities that terminal gives when it changed. A
    /// client on another terminal taking over resizes the window or focuses the pane, so each of those asks again,
    /// and asks that come while one waits to run join it.
    private func askTmux() {
        guard let tmux, !isAskingTmux.exchange(true, ordering: .acquiringAndReleasing) else { return }
        tmuxQueue.async { [self] in
            isAskingTmux.store(false, ordering: .releasing)
            let client = TmuxClient.ask(environment: tmux.environment)
            guard client != tmuxClient else { return }
            tmuxClient = client
            continuation.yield(.capabilities(tmux.capabilities.attached(to: client)))
        }
    }

    func stop() {
        queue.sync {
            Signals.deferTerminations(false)
            for source in sources { source.cancel() }
            sources.removeAll()
            continuation.finish()
        }
    }

    private func readAvailable() {
        while true {
            let count = buffer.withUnsafeMutableBytes { read(input, $0.baseAddress, $0.count) }
            if count > 0 {
                decoder.decode(buffer[..<count], into: &inputs)
                deliver()
                continue
            }
            if count == 0 || errno != EAGAIN && errno != EINTR {
                // The terminal has gone, so nothing reads it or measures it again.
                continuation.finish()
                for source in sources { source.cancel() }
                sources.removeAll()
            }
            break
        }
        guard decoder.isPending else { return }
        escapeWait += 1
        let wait = escapeWait
        // An Esc with nothing after it for this long is the key, not the start of a sequence.
        queue.asyncAfter(deadline: .now() + .milliseconds(25)) { [self] in
            guard wait == escapeWait else { return }
            decoder.flush(into: &inputs)
            deliver()
        }
    }

    private func deliver() {
        for input in inputs {
            switch input {
            case .reply(let reply) where isProbing:
                probed.replies.append(reply)
                if case .deviceAttributes = reply { finishProbe() }
            case .reply(.color(let slot, let color)) where requery != nil:
                if slot == 10 { requery?.foreground = color } else { requery?.background = color }
            case .reply(.deviceAttributes) where requery != nil:
                if let colors = requery { continuation.yield(.colors(foreground: colors.foreground, background: colors.background)) }
                requery = nil
            case .reply:
                continue
            case .event(.colorScheme(let scheme)) where isProbing:
                probed.colorScheme = scheme
            case .event(.resize(let size)):
                resize(to: size)
            case .event(let event):
                continuation.yield(event)
                // The terminal's colors may have changed while it was in the background or as it switched schemes.
                if case .focus(true) = event {
                    askForColors()
                    askTmux()
                }
                if case .colorScheme = event { askForColors() }
            }
        }
        inputs.removeAll(keepingCapacity: true)
    }

    /// Asks for the terminal's colors again, with DA1 to mark the end of its answer.
    private func askForColors() {
        guard requery == nil else { return }
        requery = (nil, nil)
        output.write(Self.colorQuery)
    }

    private static let colorQuery: [UInt8] = Array("\u{1b}]10;?\u{1b}\\\u{1b}]11;?\u{1b}\\\u{1b}[c".utf8)

    private func resized() {
        guard let measured = Self.measure(input) else { return }
        // The cell's pixels change with the font, which a resize reports too.
        resize(to: measured.cells, cellPixels: measured.cellPixels)
    }

    private func resize(to size: Size, cellPixels: Size? = nil) {
        let changed = dimensions.withLock { current in
            defer { current = (size, cellPixels ?? current.cellPixels) }
            return current.cells != size
        }
        if changed {
            continuation.yield(.resize(size))
            askTmux()
        }
    }

    private func continued() {
        // While another program has the terminal, it takes the terminal back itself after a stop.
        guard !isPaused else { return }
        RawMode.reenter()
        output.write(reentering)
        resized()
        continuation.yield(.resume)
        askTmux()
    }

    /// The terminal's size in cells and, where it says, a cell's size in pixels.
    private static func measure(_ descriptor: Int32) -> (cells: Size, cellPixels: Size?)? {
        var size = winsize()
        guard ioctl(descriptor, TIOCGWINSZ, &size) == 0, size.ws_col > 0, size.ws_row > 0 else { return nil }
        let cells = Size(columns: Int(size.ws_col), rows: Int(size.ws_row))
        let pixels = size.ws_xpixel > 0 && size.ws_ypixel > 0
            ? Size(columns: Int(size.ws_xpixel) / cells.columns, rows: Int(size.ws_ypixel) / cells.rows) : nil
        return (cells, pixels)
    }
}
