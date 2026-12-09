#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The terminal outside tmux, as tmux knows the client it draws for. Inside tmux, Starling asks tmux about that
/// terminal rather than probing it, since tmux answers the probe itself and keeps to itself the terminal's answers
/// to queries passed through it.
public struct TmuxClient: Hashable, Sendable {
    /// Its name and version, such as "ghostty 1.4.0", as tmux learned it with XTVERSION.
    public var terminal: String
    /// What tmux knows the terminal does, such as RGB for truecolor.
    public var features: Set<String>
    /// Whether tmux passes escape sequences through to the terminal from the pane even while it's hidden:
    /// `allow-passthrough` set to `all`. With `on`, tmux drops what a hidden pane sends, an image among it.
    public var passesThrough: Bool

    public init(terminal: String, features: Set<String> = [], passesThrough: Bool = false) {
        self.terminal = terminal
        self.features = features
        self.passesThrough = passesThrough
    }

    /// Whether the terminal draws kitty's Unicode placeholders through tmux: Ghostty or kitty, which tmux gives
    /// truecolor so a placeholder's ink keeps its image's id, with every passthrough allowed.
    var drawsPlaceholders: Bool {
        let name = terminal.lowercased()
        return passesThrough && features.contains("RGB") && (name.hasPrefix("ghostty") || name.hasPrefix("kitty"))
    }

    /// What Starling asks tmux: the client's terminal, its features and the pane's `allow-passthrough`.
    static let format = "#{client_termtype}\t#{client_termfeatures}\t#{allow-passthrough}"

    /// Reads tmux's answer to `format`, or nil when no client is attached.
    init?(answer: String) {
        let fields = answer.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 3, !fields[0].isEmpty else { return nil }
        self.init(terminal: String(fields[0]), features: Set(fields[1].split(separator: ",").map(String.init)),
                  passesThrough: fields[2] == "all")
    }

    /// Asks the tmux this process runs in about the terminal it draws for. Nil outside tmux, or when tmux doesn't
    /// answer within a moment.
    static func ask(environment: [String: String]) -> TmuxClient? {
        guard environment["TMUX"] != nil else { return nil }
        var arguments = ["tmux", "display-message", "-p"]
        if let pane = environment["TMUX_PANE"] { arguments += ["-t", pane] }
        arguments.append(format)
        return run(arguments).flatMap { TmuxClient(answer: $0) }
    }

    /// Runs a command found on the path, and returns the first line it writes within half a second.
    private static func run(_ arguments: [String]) -> String? {
        var pipe: [Int32] = [0, 0]
        guard Darwin.pipe(&pipe) == 0 else { return nil }
        defer { close(pipe[0]) }
        var actions = posix_spawn_file_actions_t(bitPattern: 0)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, pipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addclose(&actions, pipe[0])
        posix_spawn_file_actions_addclose(&actions, pipe[1])
        let argv = arguments.map { strdup($0) } + [nil]
        defer { for pointer in argv { free(pointer) } }
        var process: pid_t = 0
        let status = posix_spawnp(&process, arguments[0], &actions, nil, argv, environ)
        close(pipe[1])
        guard status == 0 else { return nil }
        var output: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 1024)
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
        while !output.contains(10), ContinuousClock.now < deadline {
            var poll = pollfd(fd: pipe[0], events: Int16(POLLIN), revents: 0)
            guard Darwin.poll(&poll, 1, 50) >= 0 else { break }
            guard poll.revents != 0 else { continue }
            let count = read(pipe[0], &buffer, buffer.count)
            guard count > 0 else { break }
            output += buffer[..<count]
        }
        if !output.contains(10) { kill(process, SIGKILL) }
        waitpid(process, nil, 0)
        guard let end = output.firstIndex(of: 10) else { return nil }
        return String(decoding: output[..<end], as: UTF8.self)
    }
}
