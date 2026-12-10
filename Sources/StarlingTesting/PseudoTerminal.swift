import Foundation
import Starling

/// A program running full screen in a pseudo-terminal of a test's own, as a person runs it in a terminal. It answers
/// the program's capability probe as the terminal it plays does, reads what the program draws into a `TestTerminal`
/// frame by frame, and types keys as a terminal without the kitty keyboard protocol sends them, so a test or a
/// benchmark can press keys and wait for what a person would see.
///
/// Its state is only touched on its queue, where it reads whenever the program writes, and a test waiting on the
/// program is woken by what it writes rather than by checking on a timer.
public final class PseudoTerminal: @unchecked Sendable {
    /// How a plain terminal with synchronized output answers the probe: it has mode 2026, so the test terminal knows
    /// where each frame ends, then DA1. It answers nothing else, which leaves a program on its fallbacks.
    public static let plainTerminal = "\u{1b}[?2026;2$y\u{1b}[?62;22c"

    private let queue = DispatchQueue(label: "Starling.PseudoTerminal")
    private let terminal: Int32
    private let answers: [UInt8]
    private var screen: TestTerminal
    /// The program's exit status once it has exited, as a shell reports it.
    private var exitStatus: Int32?
    /// How much of a DA1 query the program's last bytes began, for a query that two reads split.
    private var queryMatched = 0
    /// Reads whenever the program writes, as a terminal never stops reading, so a program never blocks on a full
    /// terminal while a test does something else. It pauses once the program's side closes.
    private var reader: DispatchSourceRead?
    private var isReading = true
    /// Hears the program exit, which it may do while something it started still holds the terminal open.
    private var exits: DispatchSourceProcess?
    private var bytes = [UInt8](repeating: 0, count: 1 << 16)
    /// The tests waiting on the program, each settled once what it waits for shows, can't, or its time is up.
    private var waiters: [Waiter] = []
    private var waitersMade = 0

    /// Why the program didn't do what a test waited for.
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// The program's process.
    public let processIdentifier: pid_t

    /// Starts `executable` with `arguments` in a terminal of `size`, leading a session of its own whose controlling
    /// terminal is this one, as a shell starts a program, so a resize reaches it. The program starts with no signal
    /// blocked or ignored, whatever thread starts it, and with no file of the test's open but the terminal, so it
    /// never holds a pipe another test is waiting to see closed. It inherits the test's environment as an
    /// `xterm-256color` that claims no colors of its own, plus `environment`.
    /// The terminal answers each DA1 the program sends with `answers`.
    public init(_ executable: String, arguments: [String] = [], environment: [String: String] = [:],
                size: Size = Size(columns: 140, rows: 40), answers: String = PseudoTerminal.plainTerminal) throws(Failure) {
        guard access(executable, X_OK) == 0 else { throw Failure("Couldn't start \(executable): it isn't executable.") }
        let environment = ProcessInfo.processInfo.environment.filter { !["NO_COLOR", "COLORTERM"].contains($0.key) }
            .merging(["TERM": "xterm-256color"]) { $1 }.merging(environment) { $1 }
        var window = winsize(ws_row: UInt16(size.rows), ws_col: UInt16(size.columns), ws_xpixel: 0, ws_ypixel: 0)
        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for pointer in argv + envp { free(pointer) } }
        var none = sigset_t()
        sigemptyset(&none)
        let files = Self.highestOpenFile() + 64

        // posix_spawn opens the terminal before the new session exists, so the program would have no controlling
        // terminal. forkpty makes the session and its terminal. Between fork and exec, the child may only call what's
        // safe while another thread holds a lock, so it resets its signals and executes the program with values made
        // before the fork and no Swift generics, whose metadata takes a lock the first time.
        var terminal: Int32 = 0
        let process = argv.withUnsafeBufferPointer { argv in
            envp.withUnsafeBufferPointer { envp in
                let path = argv[0], arguments = argv.baseAddress, entries = envp.baseAddress
                let process = forkpty(&terminal, nil, nil, &window)
                if process == 0 {
                    sigprocmask(SIG_SETMASK, &none, nil)
                    var signal: Int32 = 1
                    while signal < NSIG {
                        _ = Darwin.signal(signal, SIG_DFL)
                        signal += 1
                    }
                    var file: Int32 = 3
                    while file < files {
                        _ = fcntl(file, F_SETFD, FD_CLOEXEC)
                        file += 1
                    }
                    execve(path, arguments, entries)
                    _exit(127)
                }
                return process
            }
        }
        guard process > 0 else { throw Failure("Couldn't start \(executable): \(String(cString: strerror(errno))).") }
        _ = fcntl(terminal, F_SETFD, FD_CLOEXEC)
        self.terminal = terminal
        self.processIdentifier = process
        self.answers = Array(answers.utf8)
        screen = TestTerminal(size: size)
        let reader = DispatchSource.makeReadSource(fileDescriptor: terminal, queue: queue)
        reader.setEventHandler { [weak self] in
            guard let self else { return }
            _ = readChunk()
            if !isReading { reap() }
            settle()
        }
        reader.setCancelHandler { close(terminal) }
        let exits = DispatchSource.makeProcessSource(identifier: process, eventMask: .exit, queue: queue)
        exits.setEventHandler { [weak self] in
            self?.reap(waiting: true)
            self?.settle()
        }
        self.reader = reader
        self.exits = exits
        reader.resume()
        exits.resume()
    }

    /// The highest file this process has open. A process may open thousands, so the child marks only those up to a
    /// little past it, since files open lowest first.
    private static func highestOpenFile() -> Int32 {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let size = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0)
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: max(0, Int(size)) / stride + 64)
        let filled = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        return files.prefix(max(0, Int(filled)) / stride).map(\.proc_fd).max() ?? STDERR_FILENO
    }

    deinit {
        if exitStatus == nil {
            kill(processIdentifier, SIGKILL)
            waitpid(processIdentifier, nil, 0)
        }
        exits?.cancel()
        // Ending the reader closes the terminal, once it's done with it.
        if !isReading { reader?.resume() }
        reader?.cancel()
    }

    /// Waits until a whole frame shows what `condition` looks for, and returns the screen's text. It fails if the
    /// program exits or draws nothing that matches before `timeout`. The condition is checked whenever the program
    /// writes, and every 20 ms besides, for one that waits on time.
    @discardableResult
    public func wait(for what: String, timeout: Duration = .seconds(15),
                     until condition: @escaping @Sendable (TestTerminal) -> Bool) async throws(Failure) -> String {
        try await wait(for: what, timeout: timeout, rechecking: .milliseconds(20), until: condition)
    }

    /// Waits until the screen's text shows `text`, which only what the program writes can bring.
    @discardableResult
    public func wait(for text: String, timeout: Duration = .seconds(15)) async throws(Failure) -> String {
        try await wait(for: "“\(text)”", timeout: timeout, rechecking: nil) { $0.screen.contains(text) }
    }

    private func wait(for what: String, timeout: Duration, rechecking interval: Duration?,
                      until condition: @escaping @Sendable (TestTerminal) -> Bool) async throws(Failure) -> String {
        try await waiting(timeout: timeout, rechecking: interval) { [self] timedOut in
            if !screen.isSynchronizing, condition(screen) { return .success(screen.screen) }
            if let exitStatus {
                return .failure(Failure("It exited with status \(exitStatus) before it showed \(what):\n\(screen.screen)"))
            }
            return timedOut ? .failure(Failure("It never showed \(what):\n\(screen.screen)")) : nil
        }
    }

    /// Presses keys as a terminal without the kitty keyboard protocol sends them, and returns the moment the program
    /// could read them, for timing what they cause.
    @discardableResult
    public func press(_ keys: Key...) async throws(Failure) -> ContinuousClock.Instant {
        try await send(keys.flatMap(\.legacyBytes))
    }

    /// Types text, as a person types it, and returns the moment the program could read it.
    @discardableResult
    public func type(_ text: String) async throws(Failure) -> ContinuousClock.Instant {
        try await send(Array(text.utf8))
    }

    /// Resizes the terminal, which tells the program with SIGWINCH.
    public func resize(to size: Size) async throws(Failure) {
        try await onQueue { [self] () throws(Failure) in
            var window = winsize(ws_row: UInt16(size.rows), ws_col: UInt16(size.columns), ws_xpixel: 0, ws_ypixel: 0)
            guard ioctl(terminal, TIOCSWINSZ, &window) == 0 else { throw Failure("Couldn't resize the terminal.") }
            screen.resize(to: size)
        }
    }

    /// Presses `key`, ⌃C unless it says otherwise, and returns the program's exit status once it exits, as a shell
    /// reports it: its exit code, or 128 and the signal that ended it.
    public func quit(with key: Key = Key("c", .control), timeout: Duration = .seconds(15)) async throws(Failure)
        -> Int32 {
        try await press(key)
        return try await waitForExit(within: timeout)
    }

    /// Sends the program `signal`, as `kill` or a closing window does, and returns its exit status once it exits, as a
    /// shell reports it.
    public func quit(with signal: Int32, timeout: Duration = .seconds(15)) async throws(Failure) -> Int32 {
        guard kill(processIdentifier, signal) == 0 else { throw Failure("Couldn't signal it.") }
        return try await waitForExit(within: timeout)
    }

    private func waitForExit(within timeout: Duration) async throws(Failure) -> Int32 {
        try await waiting(timeout: timeout) { [self] timedOut in
            if let exitStatus { return .success(exitStatus) }
            return timedOut ? .failure(Failure("It didn't quit:\n\(screen.screen)")) : nil
        }
    }

    /// A test waiting on the program. Given whether its time is up, `settle` resumes the test and returns true once
    /// the wait is over.
    private struct Waiter {
        let id: Int
        let settle: (_ timedOut: Bool) -> Bool
    }

    /// Waits until `outcome` has one, which it's asked for now, whenever the program writes or exits, every
    /// `interval` if there's one, and when `timeout` is up, when it must give one.
    private func waiting<T: Sendable>(timeout: Duration, rechecking interval: Duration? = nil,
                                      until outcome: @escaping @Sendable (_ timedOut: Bool) -> Result<T, Failure>?)
        async throws(Failure) -> T {
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<T, Failure>, Never>) in
            queue.async { [self] in
                waitersMade += 1
                let id = waitersMade
                let waiter = Waiter(id: id) { timedOut in
                    guard let result = outcome(timedOut) else { return false }
                    continuation.resume(returning: result)
                    return true
                }
                guard !waiter.settle(false) else { return }
                waiters.append(waiter)
                queue.asyncAfter(deadline: .now() + timeout.dispatched) { [weak self] in self?.settle(timingOut: id) }
                if let interval { recheck(id, every: interval) }
            }
        }
        return try result.get()
    }

    private func recheck(_ id: Int, every interval: Duration) {
        queue.asyncAfter(deadline: .now() + interval.dispatched) { [weak self] in
            guard let self, waiters.contains(where: { $0.id == id }) else { return }
            settle()
            recheck(id, every: interval)
        }
    }

    /// Settles each waiting test whose wait is over, and the one with `id` whose time is up.
    private func settle(timingOut id: Int? = nil) {
        waiters.removeAll { $0.settle($0.id == id) }
    }

    private func send(_ bytes: [UInt8]) async throws(Failure) -> ContinuousClock.Instant {
        try await onQueue { [self] () throws(Failure) in
            guard write(terminal, bytes, bytes.count) == bytes.count else { throw Failure("Couldn't type into it.") }
            return .now
        }
    }

    /// Reads what the program wrote, which the reader knows is there, answering its probe, and reports whether there
    /// was any. Once the program's side closes, there's nothing more to read.
    private func readChunk() -> Bool {
        let count = read(terminal, &bytes, bytes.count)
        guard count > 0 else {
            if count == 0 || (errno != EAGAIN && errno != EINTR), isReading {
                reader?.suspend()
                isReading = false
            }
            return false
        }
        screen.read(bytes[..<count])
        answerQueries(among: count)
        return true
    }

    /// Answers each DA1 query among the first `count` bytes, since DA1 ends the probe and answering it is all a plain
    /// terminal does.
    private func answerQueries(among count: Int) {
        let query = Self.deviceAttributes
        bytes.withUnsafeBufferPointer { bytes in
            var index = 0
            while index < count {
                if queryMatched == 0 {
                    guard let escape = memchr(bytes.baseAddress! + index, 0x1b, count - index) else { return }
                    index = UnsafeRawPointer(bytes.baseAddress!).distance(to: escape) + 1
                    queryMatched = 1
                } else if bytes[index] == query[queryMatched] {
                    index += 1
                    queryMatched += 1
                    if queryMatched == query.count {
                        _ = write(terminal, answers, answers.count)
                        queryMatched = 0
                    }
                } else {
                    queryMatched = 0
                }
            }
        }
    }

    /// Notes the program's exit status once it has exited, after reading what it wrote before it did. The process
    /// source hears it exit a moment before it can be reaped, so it waits for it, while the end of the terminal, which
    /// a program can close and live on, only looks.
    private func reap(waiting: Bool = false) {
        var status: Int32 = 0
        guard exitStatus == nil else { return }
        var reaped: pid_t
        repeat { reaped = waitpid(processIdentifier, &status, waiting ? 0 : WNOHANG) } while reaped < 0 && errno == EINTR
        guard reaped == processIdentifier else { return }
        var ready = pollfd(fd: terminal, events: Int16(POLLIN), revents: 0)
        while isReading, poll(&ready, 1, 0) > 0, readChunk() {}
        let signal = status & 0x7f
        exitStatus = signal == 0 ? (status >> 8) & 0xff : 128 + signal
        exits?.cancel()
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws(Failure) -> T) async throws(Failure) -> T {
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<T, Failure>, Never>) in
            queue.async { continuation.resume(returning: Result(catching: work)) }
        }
        return try result.get()
    }

    private static let deviceAttributes = Array("\u{1b}[c".utf8)
}

extension Duration {
    fileprivate var dispatched: DispatchTimeInterval { .nanoseconds(Int(self / .nanoseconds(1))) }
}

extension Key {
    /// The bytes a terminal without the kitty keyboard protocol sends for this key.
    package var legacyBytes: [UInt8] {
        let shift = modifiers.contains(.shift), alt = modifiers.contains(.alt), control = modifiers.contains(.control)
        // xterm's modifier parameter: one more than a bit for Shift, Alt and Control.
        let parameter = 1 + (shift ? 1 : 0) + (alt ? 2 : 0) + (control ? 4 : 0)
        func csi(_ final: String, number: Int = 1) -> [UInt8] {
            Array((parameter > 1 ? "\u{1b}[\(number);\(parameter)\(final)" : number == 1 && final != "~"
                ? "\u{1b}[\(final)" : "\u{1b}[\(number)\(final)").utf8)
        }
        let prefix: [UInt8] = alt ? [0x1b] : []
        switch code {
        case .character(var character):
            if control, let ascii = character.asciiValue {
                let byte: UInt8 = switch ascii {
                case 0x61...0x7a: ascii - 0x60
                case 0x40...0x5f: ascii - 0x40
                case 0x20: 0
                default: ascii
                }
                return prefix + [byte]
            }
            if shift { character = Character(character.uppercased()) }
            return prefix + Array(String(character).utf8)
        case .enter: return prefix + [0x0d]
        case .tab: return shift ? Array("\u{1b}[Z".utf8) : prefix + [0x09]
        case .backspace: return prefix + [control ? 0x08 : 0x7f]
        case .escape: return prefix + [0x1b]
        case .up: return csi("A")
        case .down: return csi("B")
        case .right: return csi("C")
        case .left: return csi("D")
        case .home: return csi("H")
        case .end: return csi("F")
        case .insert: return csi("~", number: 2)
        case .delete: return csi("~", number: 3)
        case .pageUp: return csi("~", number: 5)
        case .pageDown: return csi("~", number: 6)
        case .function(let number) where number <= 4:
            let final = ["P", "Q", "R", "S"][number - 1]
            return parameter > 1 ? csi(final) : Array("\u{1b}O\(final)".utf8)
        case .function(let number):
            let codes = [5: 15, 6: 17, 7: 18, 8: 19, 9: 20, 10: 21, 11: 23, 12: 24]
            return csi("~", number: codes[number] ?? 24)
        }
    }
}
