import Foundation

enum NKitOperation {
    /// Convert a clean ISO/GCM into the lossless NKit preservation format.
    case convertToNKit(input: URL)
    /// Recover the original ISO/GCM from an NKit image.
    case recoverToISO(input: URL)
    /// Verify an image against the NKit redump database.
    case verify(input: URL)
}

// Wraps NKit.exe (Nanook/NKit) running under Mono on macOS.
// NKit is a .NET tool for GameCube/Wii lossless preservation. The user must
// place NKit.exe in ~/Library/Application Support/MacMan/bin and have Mono
// installed (`brew install mono`).
struct NKitTool {
    let monoURL: URL
    let exeURL: URL

    func run(
        operation: NKitOperation,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        var args: [String] = [exeURL.path, "-hide", "-log=none"]
        switch operation {
        case .convertToNKit(let input):
            args.append(input.path)
        case .recoverToISO(let input):
            args += ["-recover", input.path]
        case .verify(let input):
            args += ["-verify", input.path]
        }
        return try await ToolRunner.run(
            executableURL: monoURL,
            arguments: args,
            onOutput: onOutput
        )
    }

    static func findMono() -> URL? {
        let candidates = ["/opt/homebrew/bin/mono", "/usr/local/bin/mono", "/usr/bin/mono"]
        return candidates
            .map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// NKit writes output alongside the input — this returns the expected output URL.
    static func expectedOutputURL(for input: URL, operation: NKitOperation) -> URL {
        let dir = input.deletingLastPathComponent()
        let stem = input.deletingPathExtension().lastPathComponent
        switch operation {
        case .convertToNKit:
            // foo.iso → foo.nkit.iso (NKit's default output naming)
            return dir.appendingPathComponent("\(stem).nkit.\(input.pathExtension)")
        case .recoverToISO:
            // foo.nkit.iso → foo.iso
            let stripped = stem.replacingOccurrences(of: ".nkit", with: "")
            return dir.appendingPathComponent("\(stripped).\(input.pathExtension)")
        case .verify:
            return input
        }
    }
}
