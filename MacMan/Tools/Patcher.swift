import Foundation

enum PatchFormat: String, CaseIterable, Identifiable {
    case xdelta = "xdelta3"
    case ips = "ips"
    case bps = "bps"
    var id: String { rawValue }
    var displayName: String { rawValue.uppercased() }
    var fileExtensions: [String] {
        switch self {
        case .xdelta: return ["xdelta", "xdelta3", "patch"]
        case .ips: return ["ips"]
        case .bps: return ["bps"]
        }
    }
    var requiredToolID: String {
        switch self {
        case .xdelta: return "xdelta3"
        case .ips, .bps: return "flips"
        }
    }
}

struct XDeltaTool {
    let executableURL: URL

    func apply(
        patch: URL,
        source: URL,
        output: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["-d", "-s", source.path, patch.path, output.path],
            onOutput: onOutput
        )
    }

    func create(
        source: URL,
        target: URL,
        output: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["-e", "-s", source.path, target.path, output.path],
            onOutput: onOutput
        )
    }
}

// Floating IPS — handles IPS and BPS patches.
// https://github.com/Alcaro/Flips
struct FlipsTool {
    let executableURL: URL

    func apply(
        patch: URL,
        source: URL,
        output: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["--apply", patch.path, source.path, output.path],
            onOutput: onOutput
        )
    }

    func create(
        source: URL,
        target: URL,
        output: URL,
        format: PatchFormat,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        let formatFlag = format == .bps ? "--create" : "--create-ips"
        return try await ToolRunner.run(
            executableURL: executableURL,
            arguments: [formatFlag, source.path, target.path, output.path],
            onOutput: onOutput
        )
    }
}
