#if os(macOS)
import Foundation

/// Runs a short child process with drained output, cancellation and a deadline.
enum ChildProcess {
    nonisolated static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval, environment: [String: String] = ProcessInfo.processInfo.environment, includeStderr: Bool = true) async -> (ok: Bool, output: String) {
        let job = Job()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<(ok: Bool, output: String), Never>) in
                job.start(executable, arguments, timeout: timeout, environment: environment, includeStderr: includeStderr) { done.resume(returning: $0) }
            }
        } onCancel: {
            job.cancel()
        }
    }

    static let timedOut = "The command timed out."

    static func environment(_ base: [String: String], binary: URL) -> [String: String] {
        var env = base
        let dirs = [binary.deletingLastPathComponent().path, binary.resolvingSymlinksInPath().deletingLastPathComponent().path,
                    "/opt/homebrew/bin", "/usr/local/bin"]
        env["PATH"] = (dirs + [base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        return env
    }

    /// The login shell sees installs managed by nvm, mise and similar tools.
    static func shellLookup(_ command: String, environment: [String: String] = ProcessInfo.processInfo.environment,
                            run: (@Sendable (URL, [String], TimeInterval) async -> (ok: Bool, output: String))? = nil) async -> URL? {
        let shell = environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let binary = URL(fileURLWithPath: shell)
        let arguments = ["-lc", "command -v \(command)"]
        let result: (ok: Bool, output: String)
        if let run { result = await run(binary, arguments, 5) } else {
            result = await Self.run(binary, arguments, timeout: 5, environment: environment, includeStderr: false)
        }
        guard result.ok else { return nil }
        let path = result.output.split(whereSeparator: \.isNewline).last?.trimmingCharacters(in: .whitespaces) ?? ""
        return path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil
    }

    private final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false
        private var finished = false

        func start(_ executable: URL, _ arguments: [String], timeout: TimeInterval, environment: [String: String], includeStderr: Bool, done: @escaping @Sendable ((ok: Bool, output: String)) -> Void) {
            let p = Process()
            p.executableURL = executable
            p.arguments = arguments
            p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
            p.environment = ChildProcess.environment(environment, binary: executable)
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            p.standardInput = FileHandle.nullDevice
            let output = Output()
            let group = DispatchGroup()
            for (pipe, index) in [(out, 0), (err, 1)] {
                group.enter()
                DispatchQueue.global().async {
                    output.set(index, pipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }
            }
            let finish: @Sendable ((ok: Bool, output: String)) -> Void = { [self] result in
                guard lock.withLock({ () -> Bool in defer { finished = true; process = nil }; return !finished }) else { return }
                done(result)
            }
            p.terminationHandler = { proc in
                group.notify(queue: .global()) {
                    finish((proc.terminationStatus == 0 && proc.terminationReason == .exit, output.text(includeStderr: includeStderr)))
                }
            }
            do {
                try lock.withLock {
                    guard !cancelled else { throw CancellationError() }
                    process = p
                    try p.run()
                }
            } catch {
                try? out.fileHandleForWriting.close()
                try? err.fileHandleForWriting.close()
                finish((false, error.localizedDescription))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self, weak p] in
                guard let self, let p, !self.lock.withLock({ self.finished }) else { return }
                if p.isRunning { p.terminate() }
                finish((false, ChildProcess.timedOut))
            }
        }

        func cancel() {
            let p = lock.withLock { () -> Process? in
                cancelled = true
                return process
            }
            if let p, p.isRunning { p.terminate() }
        }
    }

    /// The two pipes' bytes, written by their readers before the group is done.
    private final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var data = [Data(), Data()]
        func set(_ i: Int, _ d: Data) { lock.withLock { data[i] = d } }
        func text(includeStderr: Bool) -> String { lock.withLock { (includeStderr ? data : [data[0]]).compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n") } }
    }
}

/// An unset or empty override leaves Claude Code's default paths in place.
enum ClaudeCodePaths {
    static func configDirectory(environment: [String: String]) -> URL? {
        guard let path = environment["CLAUDE_CONFIG_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Double quotes keep a copied path literal in a shell, including substitutions.
    static func quotedPath(_ path: String) -> String {
        var escaped = path
        for character in ["\\", "\"", "$", "`"] {
            escaped = escaped.replacingOccurrences(of: character, with: "\\" + character)
        }
        return "\"" + escaped + "\""
    }
}
#endif
