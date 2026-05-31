import Foundation

// Output format for wit COPY operations.
enum WitFormat: String, CaseIterable, Identifiable {
    case iso, wbfs, ciso, wdf
    var id: String { rawValue }
    var displayName: String { rawValue.uppercased() }
    var fileExtension: String { rawValue }
}

// Wraps `wit` (Wiimms ISO Tools) for GameCube/Wii image conversion.
// https://github.com/Wiimm/wiimms-iso-tools
struct WitTool {
    let executableURL: URL

    /// Convert one image to another format. Optionally split the output for
    /// FAT32 (4 GiB minus 32 KiB chunks) which is needed for SD cards.
    @discardableResult
    func convert(
        input: URL,
        output: URL,
        format: WitFormat,
        split: Bool = false,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        var args: [String] = ["COPY", "--quiet", "--overwrite", "--\(format.rawValue)"]
        if split { args.append("--split") }
        args += ["--DEST", output.path, input.path]
        return try await ToolRunner.run(
            executableURL: executableURL,
            arguments: args,
            onOutput: onOutput
        )
    }

    /// Verify a Wii/GameCube disc image against its internal hashes.
    @discardableResult
    func verify(
        input: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["VERIFY", input.path],
            onOutput: onOutput
        )
    }

    static func outputURL(for input: URL, format: WitFormat, outputDir: URL?) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(format.fileExtension)
    }
}
