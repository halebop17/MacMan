import Foundation

// Wraps the ECM tools (`ecm` and `unecm`) for PS1 disc image compression.
// ECM strips error-correction data from BIN tracks for a smaller archive
// that can be reconstructed losslessly.
struct EcmTool {
    let ecmURL: URL
    let unecmURL: URL

    @discardableResult
    func compress(
        input: URL,
        output: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: ecmURL,
            arguments: [input.path, output.path],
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
            executableURL: unecmURL,
            arguments: [input.path, output.path],
            onOutput: onOutput
        )
    }

    static func outputURL(for input: URL, decompress: Bool, outputDir: URL?) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        let stem = input.deletingPathExtension().lastPathComponent
        if decompress {
            // input: foo.bin.ecm → output: foo.bin
            let inner = (input.lastPathComponent as NSString).deletingPathExtension
            return dir.appendingPathComponent(inner)
        } else {
            // input: foo.bin → output: foo.bin.ecm
            let withExt = "\(stem).\(input.pathExtension).ecm"
            return dir.appendingPathComponent(withExt)
        }
    }

    // Build an EcmTool from the main `ecm` binary URL by locating `unecm` in
    // the same directory. Returns nil if the companion binary is missing.
    static func from(ecmURL: URL) -> EcmTool? {
        let dir = ecmURL.deletingLastPathComponent()
        let candidates = ["unecm", "ecm-uncompress"]
        guard let unecm = candidates
            .map({ dir.appendingPathComponent($0) })
            .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
        else { return nil }
        return EcmTool(ecmURL: ecmURL, unecmURL: unecm)
    }
}
