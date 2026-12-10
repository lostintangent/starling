import Darwin

/// The terminal's own settings, which raw mode replaces, and the bytes that undo every mode Starling sets, kept where
/// a signal handler can reach them, so the terminal goes back exactly as it was however the app exits.
enum RawMode {
    /// Takes the terminal at `descriptor` into raw mode: no echo, no line editing, and no signals from keys, so
    /// ⌃C and ⌃Z arrive as keys. `leave` is what undoes the modes the app sets after this.
    static func enter(_ descriptor: Int32, leave: [UInt8]) throws(TerminalError) {
        var settings = termios()
        guard tcgetattr(descriptor, &settings) == 0 else { throw .notATerminal }
        var raw = settings
        cfmakeraw(&raw)
        guard tcsetattr(descriptor, TCSANOW, &raw) == 0 else { throw .notATerminal }
        if !isPrepared {
            original = settings
            prepare(leave: leave)
        }
        self.descriptor = descriptor
        self.raw = raw
        isActive = true
    }

    /// Takes the terminal back into raw mode after a restore, with the settings it had before.
    static func reenter() {
        guard !isActive, descriptor >= 0 else { return }
        var raw = self.raw
        tcsetattr(descriptor, TCSANOW, &raw)
        isActive = true
    }

    /// Changes the bytes that undo the app's modes, once it knows which it sets.
    static func setLeave(_ bytes: [UInt8]) {
        let count = min(bytes.count, leave.count)
        for index in 0..<count { leave[index] = bytes[index] }
        leaveCount = count
    }

    /// Puts back the terminal's own settings, writing `bytes` rather than the whole sequence that undoes the app's
    /// modes, as handing its screen on does.
    static func restore(writing bytes: [UInt8]) {
        guard isActive else { return }
        isActive = false
        _ = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        var settings = original
        tcsetattr(descriptor, TCSANOW, &settings)
    }

    /// Writes the bytes that undo the app's modes and puts back the terminal's own settings. It uses only calls
    /// that are safe in a signal handler, and does nothing once the terminal is back.
    static func restore() {
        guard isActive else { return }
        isActive = false
        _ = write(descriptor, leave.baseAddress, leaveCount)
        var settings = original
        tcsetattr(descriptor, TCSANOW, &settings)
    }

    // A signal handler can't take a lock or allocate, so this state is plain memory, written before any handler
    // that reads it is installed.
    nonisolated(unsafe) private static var descriptor: Int32 = -1
    nonisolated(unsafe) private static var original = termios()
    nonisolated(unsafe) private static var raw = termios()
    nonisolated(unsafe) private static var leave = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 512)
    nonisolated(unsafe) private static var leaveCount = 0
    nonisolated(unsafe) private(set) static var isActive = false
    nonisolated(unsafe) private static var isPrepared = false

    private static func prepare(leave bytes: [UInt8]) {
        isPrepared = true
        setLeave(bytes)
        Signals.install()
        atexit { RawMode.restore() }
    }
}
