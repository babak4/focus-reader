// Runs the `claude` command: one process for each conversation, a line in for each question and
// lines out as the answer arrives.
import Foundation

@MainActor public final class ClaudeEngine: AskEngine {
    /// Where Claude Code's installers put the command.
    public static let usualPlaces = [
        URL(filePath: NSHomeDirectory()).appending(path: ".local/bin/claude"),
        URL(filePath: "/opt/homebrew/bin/claude"),
        URL(filePath: "/usr/local/bin/claude"),
    ]

    /// A process under way, and what has been read from it.
    private struct Conversation {
        let run: Int
        let process: Process
        let input: FileHandle
        /// Where it is written to, so that a full pipe cannot hold up the main thread.
        let writer = DispatchQueue(label: "claude input")
        let folder: URL
        var lines = LineBuffer()
        var output = ClaudeOutput()
    }

    public var onEvent: ((Int, AskEvent) -> Void)?
    public var isAvailable: Bool { command != nil }
    public var hasConversation: Bool { conversation != nil }

    private let candidates: [URL]
    private var conversation: Conversation?
    private var lastRun = 0
    /// The id of the question not yet answered in full.
    private var awaited: Int?

    public init(candidates: [URL] = ClaudeEngine.usualPlaces) {
        self.candidates = candidates
    }

    private var command: URL? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public func ask(_ message: String, id: Int) {
        guard let line = try? claudeRequestLine(message), let conversation = conversation ?? start()
        else {
            onEvent?(id, .failed(.ended))
            return
        }
        awaited = id
        let (input, process) = (conversation.input, conversation.process)
        conversation.writer.async {
            do {
                try input.write(contentsOf: line)
            } catch {
                // The reader reports the end, after what was printed: why it stopped reading, say.
                Self.stop(process)
            }
        }
    }

    /// Stops the process, if there is one.
    public func end() {
        guard let ended = conversation else { return }
        conversation = nil
        awaited = nil
        Self.stop(ended.process)
        let input = ended.input
        // After any write under way, which the process's exit cuts short.
        ended.writer.async { try? input.close() }
        try? FileManager.default.removeItem(at: ended.folder)
    }

    /// Asks the process to stop, and kills it if it has not two seconds later.
    private nonisolated static func stop(_ process: Process) {
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    /// Starts a process in an empty folder of its own, or gives nil if none can be started.
    private func start() -> Conversation? {
        guard let command else { return nil }
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "claude-\(UUID().uuidString)", directoryHint: .isDirectory)
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = command
        process.arguments = claudeArguments
        process.currentDirectoryURL = folder
        // Nothing of the app's own environment. An npm install is a script that needs the `node`
        // beside it.
        process.environment = [
            "HOME": NSHomeDirectory(), "USER": NSUserName(),
            "PATH": "\(command.deletingLastPathComponent().path):/usr/bin:/bin",
        ]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // A write after the process has gone is to fail, not to end the app.
            guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
                throw POSIXError(.EINVAL)
            }
            try process.run()
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        // The process's ends of the pipes, which would keep them open after it.
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
        lastRun += 1
        let started = Conversation(
            run: lastRun, process: process, input: input.fileHandleForWriting, folder: folder)
        conversation = started
        follow(process, output.fileHandleForReading, run: lastRun)
        return started
    }

    /// Reads on a thread of its own what the process prints, all of it before its exit is told.
    private func follow(_ process: Process, _ output: FileHandle, run: Int) {
        Thread.detachNewThread { [weak self] in
            var watched = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
            var bytes = [UInt8](repeating: 0, count: 65_536)
            /// When to give up on the pipe, once the process has exited.
            var deadline: ContinuousClock.Instant?
            while true {
                // Looked at before the pipe, so that nothing printed before the exit is missed.
                let running = process.isRunning
                // Something it started may still hold the pipe open, and even print into it.
                if !running {
                    let now = ContinuousClock.now
                    if let deadline, now > deadline { break }
                    deadline = deadline ?? now + .milliseconds(500)
                }
                let ready = poll(&watched, 1, 100)
                if ready > 0 {
                    let count = read(watched.fd, &bytes, bytes.count)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { break }
                    let data = Data(bytes[..<count])
                    // The main queue keeps the order, as separate tasks might not.
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(data, run) } }
                } else if ready < 0 && errno != EINTR {
                    break
                } else if ready == 0 && !running {
                    break
                }
            }
            // The handle closes the pipe when it goes, so it is kept until here.
            withExtendedLifetime(output) {}
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.lose(run) } }
        }
    }

    private func take(_ data: Data, _ run: Int) {
        guard conversation?.run == run else { return }
        for line in conversation?.lines.append(data) ?? [] {
            for event in conversation?.output.read(line) ?? [] {
                // A report may end the conversation.
                guard conversation?.run == run, let id = awaited else { return }
                if case .text = event {} else { awaited = nil }
                onEvent?(id, event)
            }
        }
    }

    /// The process has gone: a failure only if an answer is awaited.
    private func lose(_ run: Int) {
        guard conversation?.run == run else { return }
        let id = awaited
        end()
        if let id { onEvent?(id, .failed(.ended)) }
    }
}
