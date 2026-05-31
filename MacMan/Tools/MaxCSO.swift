import Foundation

struct MaxCSOTool {
    let executableURL: URL

    @discardableResult
    func compress(
        input: URL,
        output: URL,
        level: Int = 9,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["--level=\(level)", input.path, output.path],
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
            arguments: ["--decompress", input.path, output.path],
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
