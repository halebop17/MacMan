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

    // Verify / compare
    case verify(input: URL)
    case compare(input1: URL, input2: URL)
}

struct WiiUTool {
    /// Path to java executable
    let javaURL: URL
    /// Path to the JWUDTool.jar
    let jarURL: URL
    /// Optional common.key file (16-byte hex file)
    var commonKeyURL: URL?
    /// Optional game.key file (16-byte key file)
    var gameKeyURL: URL?

    @discardableResult
    func run(
        operation: WiiUOperation,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        let args = buildArguments(for: operation)
        return try await ToolRunner.run(
            executableURL: javaURL,
            arguments: args,
            onOutput: onOutput
        )
    }

    private func buildArguments(for operation: WiiUOperation) -> [String] {
        var args = ["-jar", jarURL.path]

        // Inject common.key if available
        if let ck = commonKeyURL {
            args += ["-commonkey", ck.path]
        }

        switch operation {
        case .compress(let input, let output):
            args += ["-in", input.path, "-out", output.deletingPathExtension().path, "-compress"]

        case .decompress(let input, let output):
            args += ["-in", input.path, "-out", output.deletingPathExtension().path, "-decompress"]

        case .extractAll(let input, let output):
            if let gk = gameKeyURL { args += ["-titleKey", gk.path] }
            args += ["-in", input.path, "-out", output.path, "-extract", "all"]

        case .extractContent(let input, let output):
            if let gk = gameKeyURL { args += ["-titleKey", gk.path] }
            args += ["-in", input.path, "-out", output.path, "-extract", "content"]

        case .extractTicket(let input, let output):
            if let gk = gameKeyURL { args += ["-titleKey", gk.path] }
            args += ["-in", input.path, "-out", output.path, "-extract", "ticket"]

        case .extractHashes(let input, let output):
            if let gk = gameKeyURL { args += ["-titleKey", gk.path] }
            args += ["-in", input.path, "-out", output.path, "-extract", "hashes"]

        case .decryptPartition(let input, let output):
            if let gk = gameKeyURL { args += ["-titleKey", gk.path] }
            args += ["-in", input.path, "-out", output.path, "-decrypt"]

        case .verify(let input):
            args += ["-verify", input.path]

        case .compare(let input1, let input2):
            args += ["-verify", "\(input1.path)|\(input2.path)"]
        }

        return args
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
