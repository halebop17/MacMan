import Foundation

enum ToolRunnerError: LocalizedError {
    case toolNotFound(String)
    case processFailed(Int32, String)

    var errorDescription: String? {
        switch self {
        case .toolNotFound(let path): return "Tool not found at path: \(path)"
        case .processFailed(let code, let stderr): return "Process exited \(code): \(stderr)"
        }
    }
}

struct ToolOutput {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    var succeeded: Bool { exitCode == 0 }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var _stdout: [String] = []
    private var _stderr: [String] = []

    func appendStdout(_ line: String) { lock.withLock { _stdout.append(line) } }
    func appendStderr(_ line: String) { lock.withLock { _stderr.append(line) } }
    var stdout: String { lock.withLock { _stdout.joined(separator: "\n") } }
    var stderr: String { lock.withLock { _stderr.joined(separator: "\n") } }
}

final class ToolRunner {
    // Run a command and stream output lines via the handler, returning final result.
    // Cancelling the surrounding Task terminates the underlying process.
    @discardableResult
    static func run(
        executableURL: URL,
        arguments: [String],
        currentDirectory: URL? = nil,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        guard FileManager.default.fileExists(atPath: executableURL.path) else {
            throw ToolRunnerError.toolNotFound(executableURL.path)
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        if let dir = currentDirectory {
            process.currentDirectoryURL = dir
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ToolOutput, Error>) in
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let collector = OutputCollector()

                // Split a chunk into non-empty lines, record them, and stream each out.
                // Many CLI tools (chdman, ffmpeg, etc.) write progress to stderr, so
                // stderr is streamed as normal log output too — success/failure is
                // signalled by the exit code and the ✓/✗ line the calling view appends.
                @Sendable func emit(_ data: Data, isStderr: Bool) {
                    guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
                    for line in text.components(separatedBy: "\n") where !line.isEmpty {
                        if isStderr { collector.appendStderr(line) } else { collector.appendStdout(line) }
                        onOutput(line)
                    }
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { emit($0.availableData, isStderr: false) }
                stderrPipe.fileHandleForReading.readabilityHandler = { emit($0.availableData, isStderr: true) }

                process.terminationHandler = { p in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    // Drain anything still buffered in the pipes after exit — the
                    // readability handlers can miss the final chunk otherwise.
                    emit(stdoutPipe.fileHandleForReading.readDataToEndOfFile(), isStderr: false)
                    emit(stderrPipe.fileHandleForReading.readDataToEndOfFile(), isStderr: true)

                    let result = ToolOutput(
                        exitCode: p.terminationStatus,
                        stdout: collector.stdout,
                        stderr: collector.stderr
                    )
                    if p.terminationStatus != 0 {
                        continuation.resume(throwing: ToolRunnerError.processFailed(
                            p.terminationStatus, result.stderr
                        ))
                    } else {
                        continuation.resume(returning: result)
                    }
                }

                do {
                    try process.run()
                } catch {
                    // run() never started the process, so terminationHandler will
                    // not fire — tear down the handlers ourselves to avoid a leak.
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    // Resolve a tool from common locations (Homebrew, PATH, app bundles).
    static func resolveExecutable(name: String, hints: [String] = []) -> URL? {
        let searchPaths = hints + [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        for path in searchPaths {
            if FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        // Fall back to `which`
        if let whichResult = try? shellOutput(command: "/usr/bin/which", args: [name]),
           !whichResult.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: whichResult.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func shellOutput(command: String, args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: command)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        try p.run()
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}
