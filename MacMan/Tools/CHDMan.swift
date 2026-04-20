import Foundation

enum CHDManOperation {
    case createFromBinCue(cue: URL, output: URL)
    case createFromISO(iso: URL, output: URL)
    case extractToCue(chd: URL, cueOutput: URL, binOutput: URL)
    case extractToISO(chd: URL, output: URL)
    case verify(chd: URL)
    case info(chd: URL)
}

struct CHDManTool {
    let executableURL: URL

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
        switch operation {
        case .createFromBinCue(let cue, let output):
            return ["createcd", "-i", cue.path, "-o", output.path]
        case .createFromISO(let iso, let output):
            return ["createcd", "-i", iso.path, "-o", output.path]
        case .extractToCue(let chd, let cueOutput, let binOutput):
            return ["extractcd", "-i", chd.path, "-o", cueOutput.path, "-ob", binOutput.path]
        case .extractToISO(let chd, let output):
            return ["extractcd", "-i", chd.path, "-o", output.path]
        case .verify(let chd):
            return ["verify", "-i", chd.path]
        case .info(let chd):
            return ["info", "-i", chd.path]
        }
    }

    static func outputURL(for input: URL, outputDir: URL?) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("chd")
    }
}
