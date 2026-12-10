import Darwin

/// The signals that would leave the terminal in raw mode on the alternate screen. Each handler puts the terminal back
/// first: a crash then goes on to the handler before it, termination and stopping go on as they would have, and a
/// terminal that continues after a stop is taken over again by the reader.
enum Signals {
    static func install() {
        // A stack overflow's handler needs a stack of its own.
        let size = 64 * 1024
        var stack = stack_t(ss_sp: UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16),
                            ss_size: size, ss_flags: 0)
        sigaltstack(&stack, nil)
        for signal in crashes { handle(signal, with: { Signals.crash($0) }, flags: SA_ONSTACK) }
        for signal in terminations { handle(signal, with: { Signals.terminate($0) }, flags: 0) }
        // The stop's handler raises the stop again from inside itself, so it mustn't be blocked there.
        handle(SIGTSTP, with: { Signals.stop($0) }, flags: SA_NODEFER)
    }

    private static let crashes = [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE, SIGSYS]
    private static let terminations = [SIGTERM, SIGINT, SIGHUP, SIGQUIT]

    /// The action each signal had before Starling's, which a crash goes on to.
    nonisolated(unsafe) private static var previous = UnsafeMutablePointer<sigaction>.allocate(capacity: Int(NSIG))

    private static func handle(_ signal: Int32, with handler: @convention(c) (Int32) -> Void, flags: Int32) {
        var action = sigaction()
        action.__sigaction_u.__sa_handler = handler
        action.sa_flags = flags
        sigemptyset(&action.sa_mask)
        sigaction(signal, &action, previous + Int(signal))
    }

    /// Leaves SIGTERM and SIGHUP to the reader while it runs, which asks the app to end, rather than ending the
    /// process at once, so the app can finish what it's doing. Their handler then does nothing, so a program the app
    /// starts gets their default actions back, as it wouldn't if they were ignored. Once the reader stops, they end
    /// the process again.
    static func deferTerminations(_ isDeferred: Bool) {
        for signal in [SIGTERM, SIGHUP] {
            var action = sigaction()
            if isDeferred {
                action.__sigaction_u.__sa_handler = { _ in }
            } else {
                action.__sigaction_u.__sa_handler = { Signals.terminate($0) }
            }
            action.sa_flags = isDeferred ? SA_RESTART : 0
            sigemptyset(&action.sa_mask)
            sigaction(signal, &action, nil)
        }
    }

    /// Ignores ⌃C's and ⌃\'s signals while another program has the terminal, as a shell waiting for a program
    /// does, and handles them again afterward.
    static func ignoreInterrupts(_ ignore: Bool) {
        for signal in [SIGINT, SIGQUIT] {
            if ignore {
                Darwin.signal(signal, SIG_IGN)
            } else {
                var action = sigaction()
                action.__sigaction_u.__sa_handler = { Signals.terminate($0) }
                sigemptyset(&action.sa_mask)
                sigaction(signal, &action, nil)
            }
        }
    }

    private static func crash(_ signal: Int32) {
        RawMode.restore()
        sigaction(signal, previous + Int(signal), nil)
        // The fault happens again on return, and a signal that was sent rather than caused is delivered on return.
        raise(signal)
    }

    private static func terminate(_ signal: Int32) {
        RawMode.restore()
        Darwin.signal(signal, SIG_DFL)
        raise(signal)
    }

    private static func stop(_ signal: Int32) {
        RawMode.restore()
        Darwin.signal(SIGTSTP, SIG_DFL)
        raise(SIGTSTP)
        // The process continues here, and the reader takes the terminal over again when it sees SIGCONT.
        handle(SIGTSTP, with: { Signals.stop($0) }, flags: SA_NODEFER)
    }
}
