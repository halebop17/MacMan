import Foundation

// All operations supported by JWUDTool
enum WiiUOperation {
    // WUD/WUX ↔ compression
    case compress(input: URL, output: URL)
    case decompress(input: URL, output: URL)

    // Extract title content files (.app / .tmd / .tik / .cert / .h3 / hashes / ticket)
    case extractAll(input: URL, output: URL)
    case extractContent(input: URL, output: URL)
    case extractTicket(input: URL, output: URL)
    case extractHashes(input: URL, output: URL)

    // Decrypt full game partition → folder
    case decryptPartition(input: URL, output: URL)
}

enum WiiUToolError: LocalizedError {
    case outputNotProduced(String)
    var errorDescription: String? {
        switch self {
        case .outputNotProduced(let name): return "JWUDTool finished but did not produce \(name)"
        }
    }
}

struct WiiUTool {
    /// Path to java executable
    let javaURL: URL
    /// Path to the JWUDTool.jar
    let jarURL: URL
    /// Optional common.key file (16 raw bytes, or a 32-char hex text file)
    var commonKeyURL: URL?
    /// Optional game.key / title-key file (16 raw bytes, or 32-char hex text)
    var gameKeyURL: URL?

    @discardableResult
    func run(
        operation: WiiUOperation,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        // JWUDTool's -compress/-decompress ignore the output name: they always write
        // a fixed `game.wux`/`game.wud` INTO the `-out` directory. So we run into a
        // private work dir and then rename the result to the caller's chosen path.
        switch operation {
        case .compress(let input, let output):
            return try await runFixedNameOutput(
                input: input, finalOutput: output,
                producedName: "game.wux", modeFlag: "-compress", onOutput: onOutput
            )
        case .decompress(let input, let output):
            return try await runFixedNameOutput(
                input: input, finalOutput: output,
                producedName: "game.wud", modeFlag: "-decompress", onOutput: onOutput
            )
        default:
            let args = buildArguments(for: operation)
            return try await ToolRunner.run(executableURL: javaURL, arguments: args, onOutput: onOutput)
        }
    }

    private func runFixedNameOutput(
        input: URL,
        finalOutput: URL,
        producedName: String,
        modeFlag: String,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws -> ToolOutput {
        let fm = FileManager.default
        let workDir = finalOutput.deletingLastPathComponent()
            .appendingPathComponent(".macman-jwud-\(UUID().uuidString)")
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        var args = ["-jar", jarURL.path]
        if let hex = Self.hexKey(from: commonKeyURL) { args += ["-commonkey", hex] }
        args += ["-in", input.path, "-out", workDir.path, modeFlag]

        let result = try await ToolRunner.run(executableURL: javaURL, arguments: args, onOutput: onOutput)

        let produced = workDir.appendingPathComponent(producedName)
        guard fm.fileExists(atPath: produced.path) else {
            throw WiiUToolError.outputNotProduced(producedName)
        }
        try? fm.removeItem(at: finalOutput)
        try fm.moveItem(at: produced, to: finalOutput)
        return result
    }

    private func buildArguments(for operation: WiiUOperation) -> [String] {
        var args = ["-jar", jarURL.path]

        // JWUDTool parses -commonkey/-titleKey as HEX STRINGS, not file paths.
        if let hex = Self.hexKey(from: commonKeyURL) {
            args += ["-commonkey", hex]
        }

        func withTitleKey(_ base: [String]) -> [String] {
            guard let hex = Self.hexKey(from: gameKeyURL) else { return base }
            return ["-titleKey", hex] + base
        }

        switch operation {
        case .compress, .decompress:
            break  // handled by runFixedNameOutput

        case .extractAll(let input, let output):
            args += withTitleKey(["-in", input.path, "-out", output.path, "-extract", "all"])

        case .extractContent(let input, let output):
            args += withTitleKey(["-in", input.path, "-out", output.path, "-extract", "content"])

        case .extractTicket(let input, let output):
            args += withTitleKey(["-in", input.path, "-out", output.path, "-extract", "ticket"])

        case .extractHashes(let input, let output):
            args += withTitleKey(["-in", input.path, "-out", output.path, "-extract", "hashes"])

        case .decryptPartition(let input, let output):
            args += withTitleKey(["-in", input.path, "-out", output.path, "-decrypt"])
        }

        return args
    }

    /// Read a key file and return it as the 32-char hex string JWUDTool expects.
    /// Accepts either a raw 16-byte key file or a 32-char hex text file.
    static func hexKey(from url: URL?) -> String? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        if data.count == 16 {
            return data.map { String(format: "%02x", $0) }.joined()
        }
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count == 32, trimmed.allSatisfy(\.isHexDigit) {
                return trimmed.lowercased()
            }
        }
        return nil
    }

    // MARK: - Output URL helpers

    static func compressedURL(for input: URL, outputDir: URL?) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("wux")
    }

    static func decompressedURL(for input: URL, outputDir: URL?) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("wud")
    }

    static func extractionDir(for input: URL, outputDir: URL?) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir.appendingPathComponent(input.deletingPathExtension().lastPathComponent)
    }

    // MARK: - Java and JAR detection helpers

    static func findJava() -> URL? {
        let candidates = ["/usr/bin/java", "/opt/homebrew/bin/java", "/usr/local/bin/java"]
        return candidates
            .map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func jarURL() -> URL? {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let jar = support.appendingPathComponent("MacMan/bin/JWUDTool.jar")
        return FileManager.default.fileExists(atPath: jar.path) ? jar : nil
    }
}
