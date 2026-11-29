import Foundation

enum RVZFormat: String, CaseIterable, Identifiable {
    case rvz = "rvz"
    case gcz = "gcz"
    case wia = "wia"
    /// Plain, uncompressed image.
    case iso = "iso"
    var id: String { rawValue }
    var displayName: String { rawValue.uppercased() }
}

enum CompressionType: String, CaseIterable, Identifiable {
    case zstd = "zstd"
    case lzma = "lzma"
    case lzma2 = "lzma2"
    case none = "none"
    var id: String { rawValue }
}

struct DolphinTool {
    let executableURL: URL

    @discardableResult
    func convert(
        input: URL,
        output: URL,
        format: RVZFormat,
        compression: CompressionType = .zstd,
        compressionLevel: Int = 5,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        var args = [
            "convert",
            "--input", input.path,
            "--output", output.path,
            "--format", format.rawValue,
        ]
        if format == .rvz {
            args += ["--compression", compression.rawValue, "--compression_level", "\(compressionLevel)"]
        }
        return try await ToolRunner.run(executableURL: executableURL, arguments: args, onOutput: onOutput)
    }

    @discardableResult
    func verify(input: URL, onOutput: @escaping @Sendable (String) -> Void = { _ in }) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["verify", "--input", input.path],
            onOutput: onOutput
        )
    }

    @discardableResult
    func header(input: URL, onOutput: @escaping @Sendable (String) -> Void = { _ in }) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["header", "--input", input.path],
            onOutput: onOutput
        )
    }

    static func outputURL(for input: URL, format: RVZFormat, outputDir: URL?) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(format.rawValue)
    }
}
