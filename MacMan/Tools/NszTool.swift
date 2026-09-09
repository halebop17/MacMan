import Foundation

// Wrapper around `nsz` (https://github.com/nicoboss/nsz), which losslessly
// compresses Nintendo Switch dumps with zStandard: NSP ↔ NSZ, XCI ↔ XCZ, and
// NCZ back to NCA.
//
// Two things make this tool unlike the rest of MacMan's helpers:
//
// 1. It refuses to do anything at all without a Nintendo `prod.keys` file —
//    including decompression, even though an NCZ header already carries the
//    keys needed to re-encrypt what it decompresses. Keys cannot be shipped,
//    so the view asks the user for one and it is passed through as `--keys`.
// 2. Upstream publishes an arm64 macOS binary and nothing for Intel. Rosetta
//    translates Intel code to ARM, not the reverse, so an Intel Mac cannot run
//    it at all.
//
// Everything runs with `--machine-readable`, which makes nsz emit one JSON
// object per line on stdout instead of drawing terminal progress bars.

enum NszToolError: LocalizedError {
    case intelUnsupported
    case keysFileMissing(URL)
    case keysNotFound
    case unsupportedInput(URL)
    case outputNotProduced(String)
    case outputSkipped(String)
    case uppercaseExtension(URL)
    case reported(String)

    var errorDescription: String? {
        switch self {
        case .intelUnsupported:
            return "nsz only ships an Apple Silicon build. Intel Macs cannot run it."
        case .keysFileMissing(let url):
            return "The selected keys file no longer exists at \(url.path)"
        case .keysNotFound:
            return "nsz needs a Nintendo prod.keys file. Choose one in the Keys row above."
        case .unsupportedInput(let url):
            return "\(url.lastPathComponent) is not an NSP, NSZ, XCI, XCZ or NCZ file."
        case .outputNotProduced(let name):
            return "nsz finished but did not produce \(name)"
        case .outputSkipped(let name):
            return "\(name) already exists and was left untouched. Turn on \"Overwrite existing files\" to replace it."
        case .uppercaseExtension(let url):
            let lowercased = url.pathExtension.lowercased()
            return "nsz only recognises lowercase file extensions. Rename \(url.lastPathComponent) to use .\(lowercased) and try again."
        case .reported(let message):
            return message
        }
    }
}

// MARK: - Options

enum NszCompressionMode: String, CaseIterable, Identifiable {
    case auto = "Automatic"
    case solid = "Solid"
    case block = "Block"

    var id: String { rawValue }

    /// nsz already picks solid for NSP and block for XCI, so `auto` passes no
    /// flag at all rather than second-guessing it per input file.
    var flag: String? {
        switch self {
        case .auto: return nil
        case .solid: return "-S"
        case .block: return "-B"
        }
    }

    var explanation: String {
        switch self {
        case .auto:
            return "Solid for NSP, block for XCI — what nsz picks on its own."
        case .solid:
            return "Best ratio. The result has to be installed or decompressed before it can run."
        case .block:
            return "Slightly larger, but supports random read access so it can be played while still compressed."
        }
    }
}

enum NszVerification: String, CaseIterable, Identifiable {
    case none = "None"
    case quick = "Quick"
    case full = "Full"

    var id: String { rawValue }

    var explanation: String {
        switch self {
        case .none:
            return "No verification pass after compressing."
        case .quick:
            return "Checks NCA hashes only. Fast, and does not change the output."
        case .full:
            return "Also checks the container hash. nsz requires --keep for this, "
                 + "so the output keeps padding and metadata for bit-identical recreation and is slightly larger."
        }
    }
}

struct NszOptions {
    var level: Int = 18
    var longDistance: Bool = false
    var mode: NszCompressionMode = .auto
    var blockSizeExponent: Int = 20
    var verification: NszVerification = .none
    var threads: Int = 0
    var overwrite: Bool = false

    static let levelRange = 1...22
    static let blockSizeRange = 14...32

    /// Human-readable size for a `--bs` exponent, e.g. 20 is 1 MB.
    static func blockSizeLabel(exponent: Int) -> String {
        let bytes = pow(2.0, Double(exponent))
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)
    }
}

// MARK: - Machine-readable events

/// One line of nsz's `--machine-readable` output.
///
/// Anything that is not a JSON object arrives as `.raw` — Python tracebacks go
/// to stderr, and `ToolRunner` streams both pipes through the same callback.
enum NszEvent {
    case progress(step: String, percent: Double?)
    case complete(file: String)
    case info(String)
    case warning(String)
    case error(code: Int, message: String)
    case summary(success: Bool, errorCount: Int)
    case heartbeat
    case raw(String)
}

// MARK: - Tool

struct NszTool {
    let executableURL: URL
    /// Explicit keys file. When nil, nsz falls back to its own search paths.
    let keysURL: URL?

    static let binaryName = "nsz"
    static let releaseVersion = "5.0.0"
    static let downloadURL =
        "https://github.com/nicoboss/nsz/releases/download/5.0.0/nsz-cli-macos-arm64"

    /// nsz aborts with this code when it cannot load a keys file.
    fileprivate static let missingKeysErrorCode = 703

    init(executableURL: URL, keysURL: URL? = nil) {
        self.executableURL = executableURL
        self.keysURL = keysURL
    }

    // MARK: - Operations

    /// nsz compares file suffixes exactly, so an uppercase extension is skipped
    /// without comment — it exits 0 having done nothing. Catch that up front
    /// rather than reporting a missing output file afterwards.
    private static func requireLowercaseExtension(_ input: URL) throws {
        let ext = input.pathExtension
        guard ext == ext.lowercased() else { throw NszToolError.uppercaseExtension(input) }
    }

    /// Compresses an NSP into an NSZ (or an XCI into an XCZ) and returns the file produced.
    @discardableResult
    func compress(
        input: URL,
        outputDir: URL?,
        options: NszOptions,
        onLog: @escaping @Sendable (String) -> Void = { _ in },
        onProgress: @escaping @Sendable (Double?, String) -> Void = { _, _ in }
    ) async throws -> URL {
        try Self.requireLowercaseExtension(input)
        guard let expected = Self.outputURL(for: input, outputDir: outputDir) else {
            throw NszToolError.unsupportedInput(input)
        }
        let before = Self.modificationDate(of: expected)

        var arguments = ["-C", "--level", String(options.level)]
        if options.longDistance { arguments.append("-L") }
        if let flag = options.mode.flag { arguments.append(flag) }
        if options.mode == .block {
            arguments += ["--bs", String(options.blockSizeExponent)]
        }
        switch options.verification {
        case .none:
            break
        case .quick:
            arguments.append("-Q")
        case .full:
            // nsz silently downgrades --verify to --quick-verify unless --keep is
            // also set, so pair them or "Full" would not be full.
            arguments += ["-V", "-K"]
        }
        if options.threads > 0 { arguments += ["--threads", String(options.threads)] }
        if options.overwrite { arguments.append("-w") }
        if let outputDir { arguments += ["--output", outputDir.path] }
        arguments.append(input.path)

        try await execute(arguments: arguments, onLog: onLog, onProgress: onProgress)
        return try Self.requireProduced(expected, unchangedFrom: before)
    }

    /// Decompresses an NSZ back to an NSP (XCZ to XCI, NCZ to NCA) and returns the file produced.
    @discardableResult
    func decompress(
        input: URL,
        outputDir: URL?,
        overwrite: Bool = false,
        onLog: @escaping @Sendable (String) -> Void = { _ in },
        onProgress: @escaping @Sendable (Double?, String) -> Void = { _, _ in }
    ) async throws -> URL {
        try Self.requireLowercaseExtension(input)
        guard let expected = Self.outputURL(for: input, outputDir: outputDir) else {
            throw NszToolError.unsupportedInput(input)
        }
        let before = Self.modificationDate(of: expected)

        var arguments = ["-D"]
        if overwrite { arguments.append("-w") }
        if let outputDir { arguments += ["--output", outputDir.path] }
        arguments.append(input.path)

        try await execute(arguments: arguments, onLog: onLog, onProgress: onProgress)
        return try Self.requireProduced(expected, unchangedFrom: before)
    }

    /// Verifies an existing NSP, NSZ, XCI or XCZ. Throws if nsz reports a mismatch.
    func verify(
        input: URL,
        quick: Bool,
        onLog: @escaping @Sendable (String) -> Void = { _ in },
        onProgress: @escaping @Sendable (Double?, String) -> Void = { _, _ in }
    ) async throws {
        try Self.requireLowercaseExtension(input)
        try await execute(
            arguments: [quick ? "-Q" : "-V", input.path],
            onLog: onLog,
            onProgress: onProgress
        )
    }

    // MARK: - Process execution

    private func execute(
        arguments: [String],
        onLog: @escaping @Sendable (String) -> Void,
        onProgress: @escaping @Sendable (Double?, String) -> Void
    ) async throws {
        guard Self.isAppleSilicon else { throw NszToolError.intelUnsupported }

        var prefix = ["--machine-readable"]
        if let keysURL {
            guard FileManager.default.fileExists(atPath: keysURL.path) else {
                throw NszToolError.keysFileMissing(keysURL)
            }
            prefix += ["--keys", keysURL.path]
        }

        let sink = NszEventSink()
        do {
            _ = try await ToolRunner.run(
                executableURL: executableURL,
                arguments: prefix + arguments
            ) { line in
                switch Self.parseEvent(line) {
                case .heartbeat:
                    break
                case .progress(let step, let percent):
                    onProgress(percent.map { min(max($0 / 100, 0), 1) }, step)
                case .complete(let file):
                    onProgress(1, "Finished")
                    if !file.isEmpty { onLog("Finished \((file as NSString).lastPathComponent)") }
                case .info(let message):
                    onLog(message)
                case .warning(let message):
                    onLog("⚠︎ \(message)")
                case .error(let code, let message):
                    sink.record(errorCode: code, message: message)
                    onLog("✗ \(Self.firstLine(of: message))")
                case .summary(let success, let errorCount):
                    if !success {
                        sink.recordFailedSummary()
                        onLog("✗ nsz reported \(errorCount) failed file(s)")
                    }
                case .raw(let text):
                    onLog(text)
                }
            }
        } catch {
            throw sink.failure(fallback: error)
        }

        // nsz exits 0 for some partial failures, so the summary line is the
        // authority on whether the run actually succeeded. Individual error
        // lines are not: codes like 300 are emitted while scanning the output
        // folder and leave the conversion itself untouched.
        if sink.sawFailure {
            throw sink.failure(fallback: NszToolError.reported("nsz reported an error"))
        }
    }

    /// Confirms nsz actually wrote the output, rather than skipping the file.
    ///
    /// Without `--overwrite` nsz leaves an existing output alone and mentions it
    /// only in a warning, so the file being present proves nothing — an untouched
    /// modification date is the reliable tell.
    private static func requireProduced(_ url: URL, unchangedFrom before: Date?) throws -> URL {
        guard let after = modificationDate(of: url) else {
            throw NszToolError.outputNotProduced(url.lastPathComponent)
        }
        if let before, before == after {
            throw NszToolError.outputSkipped(url.lastPathComponent)
        }
        return url
    }

    private static func modificationDate(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    // MARK: - Event parsing

    static func parseEvent(_ line: String) -> NszEvent {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String
        else {
            return .raw(line)
        }

        switch type {
        case "heartbeat":
            return .heartbeat
        case "progress":
            let step = object["step"] as? String ?? "Working"
            return .progress(step: step, percent: object["percent"] as? Double)
        case "complete":
            return .complete(file: object["file"] as? String ?? "")
        case "info":
            return .info(object["message"] as? String ?? trimmed)
        case "warning":
            return .warning(object["message"] as? String ?? trimmed)
        case "error":
            return .error(
                code: object["code"] as? Int ?? 0,
                message: object["message"] as? String ?? trimmed
            )
        case "summary":
            return .summary(
                success: object["success"] as? Bool ?? false,
                errorCount: object["errorCount"] as? Int ?? 0
            )
        default:
            return .raw(line)
        }
    }

    /// nsz's key-loading error lists every path it searched, which is far too
    /// long for a log row — keep only the first meaningful line.
    fileprivate static func firstLine(of message: String) -> String {
        message
            .split(separator: "\n", omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? message
    }

    // MARK: - Keys

    /// The locations nsz searches on its own, in the order it searches them.
    /// The binary's own directory is included because nsz resolves keys relative
    /// to `argv[0]`, which for the standalone build is the executable itself.
    static func defaultKeysLocations() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var directories = [
            ToolDetector.binDir,
            home.appendingPathComponent(".switch"),
        ]
        // nsz honours XDG_CONFIG_HOME and only falls back to ~/.config/nsz when
        // it is unset, so following the same rule keeps the two searches identical.
        if let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
            directories.append(URL(fileURLWithPath: xdg).appendingPathComponent("nsz"))
        } else {
            directories.append(home.appendingPathComponent(".config/nsz"))
        }
        return directories.flatMap {
            [$0.appendingPathComponent("prod.keys"), $0.appendingPathComponent("keys.txt")]
        }
    }

    /// A keys file nsz would find without being told where to look, if any.
    static func discoveredKeysFile() -> URL? {
        defaultKeysLocations().first { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: - Output naming

    /// The extension nsz writes for a given input, or nil if it does not handle it.
    static func outputExtension(for input: URL) -> String? {
        switch input.pathExtension.lowercased() {
        case "nsp": return "nsz"
        case "xci": return "xcz"
        case "nsz": return "nsp"
        case "xcz": return "xci"
        case "ncz": return "nca"
        default: return nil
        }
    }

    static func outputURL(for input: URL, outputDir: URL?) -> URL? {
        guard let ext = outputExtension(for: input) else { return nil }
        let directory = outputDir ?? input.deletingLastPathComponent()
        return directory
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(ext)
    }

    // MARK: - Architecture

    /// True on Apple Silicon, including when MacMan itself is running translated.
    ///
    /// A process under Rosetta sees no arm64 capability, so `hw.optional.arm64`
    /// alone would misreport an Intel build running on an M-series Mac.
    static var isAppleSilicon: Bool {
        sysctlFlag("hw.optional.arm64") == 1 || sysctlFlag("sysctl.proc_translated") == 1
    }

    private static func sysctlFlag(_ name: String) -> Int32 {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return 0 }
        return value
    }
}

// MARK: - Error capture

/// Collects the failure nsz reported while its output was streaming, so the
/// thrown error can say what went wrong instead of quoting a Python traceback.
///
/// Written from the pipe queue and read after the process exits, hence the lock.
private final class NszEventSink: @unchecked Sendable {
    private let lock = NSLock()
    private var lastErrorCode: Int?
    private var lastErrorMessage: String?
    private var failedSummary = false

    func record(errorCode: Int, message: String) {
        lock.withLock {
            lastErrorCode = errorCode
            lastErrorMessage = message
        }
    }

    func recordFailedSummary() {
        lock.withLock { failedSummary = true }
    }

    var sawFailure: Bool {
        lock.withLock { failedSummary }
    }

    /// The most useful error for the run, falling back to whatever ToolRunner threw.
    func failure(fallback: Error) -> Error {
        let (code, message) = lock.withLock { (lastErrorCode, lastErrorMessage) }
        if code == NszTool.missingKeysErrorCode { return NszToolError.keysNotFound }
        if let message, !message.isEmpty {
            return NszToolError.reported(NszTool.firstLine(of: message))
        }
        return fallback
    }
}
