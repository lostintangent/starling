#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A short-lived command Starling runs beside the terminal, such as `tmux` or `pbcopy`, away from the terminal itself.
enum Subprocess {
    /// Runs a command found on the path with `input` on its standard input, and returns the first line it writes
    /// within half a second, or nil when it writes none.
    @discardableResult
    static func run(_ arguments: [String], input: [UInt8] = []) -> String? {
        var output: [Int32] = [0, 0], feed: [Int32] = [0, 0]
        guard pipe(&output) == 0 else { return nil }
        defer { close(output[0]) }
        guard pipe(&feed) == 0 else {
            close(output[1])
            return nil
        }
        var actions = posix_spawn_file_actions_t(bitPattern: 0)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, feed[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, output[1], STDOUT_FILENO)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        for descriptor in output + feed { posix_spawn_file_actions_addclose(&actions, descriptor) }
        let argv = arguments.map { strdup($0) } + [nil]
        defer { for pointer in argv { free(pointer) } }
        var process: pid_t = 0
        let status = posix_spawnp(&process, arguments[0], &actions, nil, argv, environ)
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
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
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
