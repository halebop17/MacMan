import Foundation

enum CHDManOperation {
    /// CD-based media (PS1, Dreamcast, Saturn, Sega CD) from a cue/gdi/bin/img/iso.
    case createCD(input: URL, output: URL)
    /// DVD-based media (PS2, GameCube, Wii) from an ISO. `createcd` rejects these.
    case createDVD(input: URL, output: URL)
    case extractToCue(chd: URL, cueOutput: URL, binOutput: URL)
    /// Extract a DVD-based CHD back to a raw ISO via `extractdvd`.
    case extractToISO(chd: URL, output: URL)
}

struct CHDManTool {
    let executableURL: URL

    @discardableResult
    func run(
        operation: CHDManOperation,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        let args = arguments(for: operation)
        return try await ToolRunner.run(
            executableURL: executableURL,
            arguments: args,
            onOutput: onOutput
        )
    }

    private func arguments(for operation: CHDManOperation) -> [String] {
        // `-f` forces overwriting an existing output. Without it chdman aborts with
        // "file already exists" on any re-run, or when a partial file is left behind
        // by a cancelled job (Cancel terminates chdman mid-write).
        switch operation {
        case .createCD(let input, let output):
            return ["createcd", "-f", "-i", input.path, "-o", output.path]
        case .createDVD(let input, let output):
            return ["createdvd", "-f", "-i", input.path, "-o", output.path]
        case .extractToCue(let chd, let cueOutput, let binOutput):
            return ["extractcd", "-f", "-i", chd.path, "-o", cueOutput.path, "-ob", binOutput.path]
        case .extractToISO(let chd, let output):
            return ["extractdvd", "-f", "-i", chd.path, "-o", output.path]
        }
    }

    static func outputURL(for input: URL, outputDir: URL?) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("chd")
    }
}
