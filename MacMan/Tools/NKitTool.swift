import Foundation

enum NKitOperation {
    /// Convert a clean ISO/GCM into the lossless NKit preservation format.
    case convertToNKit(input: URL)
    /// Convert an NKit image directly back to a plain ISO/GCM.
    case convertToISO(input: URL)
}

// Wraps the NKit v1 command-line front-ends running under Mono on macOS.
//
// NKit has no single runnable `NKit.exe` — the core is a class library
// (NKit.dll). The command-line work is done by separate executables that each
// take a bare list of files/paths (no flags); all options come from the
// `NKit.dll.config` file that sits next to them. The user places the NKit v1
// tool files in ~/Library/Application Support/MacMan/bin and installs Mono.
struct NKitTool {
    let monoURL: URL
    /// Directory that holds the NKit executables (derived from a detected .exe).
    let toolsDir: URL

    init(monoURL: URL, toolURL: URL) {
        self.monoURL = monoURL
        self.toolsDir = toolURL.deletingLastPathComponent()
    }

    @discardableResult
    func run(
        operation: NKitOperation,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        let exeName: String
        let input: URL
        switch operation {
        case .convertToNKit(let i): exeName = "ConvertToNKit.exe"; input = i
        // ConvertToISO.exe is the direct complement of ConvertToNKit.exe. (The
        // separate RecoverToISO.exe needs Redump DAT + recovery data the app does
        // not provision, so it is not used here.)
        case .convertToISO(let i):  exeName = "ConvertToISO.exe";  input = i
        }
        let exe = toolsDir.appendingPathComponent(exeName)
        // The NKit console apps take a bare file/path list — options live in
        // NKit.dll.config, not on the command line.
        return try await ToolRunner.run(
            executableURL: monoURL,
            arguments: [exe.path, input.path],
            onOutput: onOutput
        )
    }

    /// The executable that must exist for NKit to be considered installed.
    static let markerExecutable = "ConvertToNKit.exe"

    static func findMono() -> URL? {
        let candidates = [
            "/opt/homebrew/bin/mono",
            "/usr/local/bin/mono",
            "/usr/bin/mono",
            "/Library/Frameworks/Mono.framework/Versions/Current/bin/mono",
        ]
        return candidates
            .map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
