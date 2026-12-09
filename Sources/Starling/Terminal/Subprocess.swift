#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A short-lived command Starling runs beside the terminal, such as `tmux` or `pbcopy`, away from the terminal itself.
/// It has only its own input and output open, and its pipes are closed in any other program the app starts, so a
/// command never waits on one that another program holds open.
enum Subprocess {
    /// Runs a command found on the path with `input` on its standard input, which it reads before it answers, and
    /// returns the first line it writes before it exits, or nil when it writes none. A command that takes longer
    /// than `timeout` is stopped. Nothing waits on it but the thread that runs it, so the timeout is generous, since
    /// starting a command on a busy Mac can take a good part of a second.
    @discardableResult
    static func run(_ arguments: [String], input: [UInt8] = [], timeout: Duration = .seconds(3)) -> String? {
        var output: [Int32] = [0, 0], feed: [Int32] = [0, 0]
        guard pipe(&output) == 0 else { return nil }
        defer { close(output[0]) }
        guard pipe(&feed) == 0 else {
            close(output[1])
            return nil
        }
        for descriptor in output + feed { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }
        var actions = posix_spawn_file_actions_t(bitPattern: 0)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, feed[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, output[1], STDOUT_FILENO)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        var attributes = posix_spawnattr_t(bitPattern: 0)
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
        let argv = arguments.map { strdup($0) } + [nil]
        defer { for pointer in argv { free(pointer) } }
        var process: pid_t = 0
        let status = posix_spawnp(&process, arguments[0], &actions, &attributes, argv, environ)
        close(output[1])
        close(feed[0])
        guard status == 0 else {
            close(feed[1])
            return nil
        }
        // A pipe holds far more than a clipboard's text, and a command that stops reading is given up on below.
        var written = 0
        while written < input.count {
            let count = input[written...].withUnsafeBytes { write(feed[1], $0.baseAddress, $0.count) }
            guard count > 0 else { break }
            written += count
        }
        close(feed[1])
        var line: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 1024)
        let deadline = ContinuousClock.now.advanced(by: timeout)
        var exited = false
        while !exited, ContinuousClock.now < deadline {
            var poll = pollfd(fd: output[0], events: Int16(POLLIN), revents: 0)
            guard Darwin.poll(&poll, 1, 50) >= 0 else { break }
            guard poll.revents != 0 else { continue }
            let count = read(output[0], &buffer, buffer.count)
            if count > 0 { line += buffer[..<count] } else { exited = true }
        }
        if !exited { kill(process, SIGKILL) }
        waitpid(process, nil, 0)
        guard let end = line.firstIndex(of: 10) else { return line.isEmpty ? nil : String(decoding: line, as: UTF8.self) }
        return String(decoding: line[..<end], as: UTF8.self)
    }
}
