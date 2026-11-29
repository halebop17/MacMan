import Foundation

struct MaxCSOTool {
    let executableURL: URL

    // maxcso has no numeric compression "level" — it trials several methods and
    // keeps the smallest. The output must be passed via `-o`; a bare positional
    // second path is treated as another *input* ("Too few output files").
    @discardableResult
    func compress(
        input: URL,
        output: URL,
        zso: Bool = false,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        // ZSO (lz4) is what Open PS2 Loader reads; plain CSO is for the PSP.
        let format = zso ? ["--format=zso"] : []
        return try await ToolRunner.run(
            executableURL: executableURL,
            arguments: format + [input.path, "-o", output.path],
            onOutput: onOutput
        )
    }

    /// Reads every block of a CSO/ZSO (`--crc`), so a damaged file fails here.
    @discardableResult
    func check(input: URL, onOutput: @escaping @Sendable (String) -> Void = { _ in }) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["--crc", input.path],
            onOutput: onOutput
        )
    }

    @discardableResult
    func decompress(
        input: URL,
        output: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["--decompress", input.path, "-o", output.path],
            onOutput: onOutput
        )
    }

    static func outputURL(for input: URL, decompress: Bool, outputDir: URL?) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        let ext = decompress ? "iso" : "cso"
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(ext)
    }
}
