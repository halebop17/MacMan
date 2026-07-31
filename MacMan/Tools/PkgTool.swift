import Foundation

// Wrapper around PkgTool.Core from LibOrbisPkg (https://github.com/maxton/LibOrbisPkg),
// which builds PS4 fake PKGs from GP4 projects and unpacks PKGs back into a GP4
// project plus its loose files.
//
// The only published macOS build is an x86_64 .NET Core single-file binary, so on
// Apple Silicon it runs under Rosetta 2. It self-extracts ~70 MB into $TMPDIR on
// first launch, which makes the very first conversion noticeably slower.

enum PkgToolError: LocalizedError {
    case rosettaMissing
    case projectUnreadable(URL)
    case pkgNotProduced(String)
    case projectNotProduced(URL)

    var errorDescription: String? {
        switch self {
        case .rosettaMissing:
            return "PkgTool is an Intel binary and needs Rosetta 2. Install it with: "
                 + "softwareupdate --install-rosetta --agree-to-license"
        case .projectUnreadable(let url):
            return "Could not read the GP4 project at \(url.lastPathComponent) — it may not be a valid GP4 file."
        case .pkgNotProduced(let name):
            return "PkgTool finished but did not produce \(name)"
        case .projectNotProduced(let url):
            return "PkgTool finished but did not produce a GP4 project in \(url.lastPathComponent)"
        }
    }
}

struct PkgTool {
    let executableURL: URL

    static let binaryName = "PkgTool.Core"
    static let downloadURL =
        "https://github.com/maxton/LibOrbisPkg/releases/download/v0.2/PkgTool.Core-osx-x64-0.2.231.zip"

    /// The GP4 file a `pkg_makegp4` run writes into its output directory.
    static let generatedProjectName = "Project.gp4"

    // MARK: - GP4 → PKG

    /// Builds a fake PKG from a GP4 project and returns the file it produced.
    ///
    /// `pkg_build` names the output after the project's content ID and drops it in
    /// `outputDir`, so the caller does not get to choose the filename.
    @discardableResult
    func buildPkg(
        project: URL,
        outputDir: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> URL {
        try Self.requireRosetta()

        guard let gp4 = Gp4Document(contentsOf: project) else {
            throw PkgToolError.projectUnreadable(project)
        }
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        // PkgTool resolves each file's orig_path relative to the directory holding
        // the GP4, so a rewritten copy has to sit beside the original.
        let projectToBuild = try gp4.materializedForBuilding(onOutput: onOutput)
        defer { if projectToBuild != project { try? FileManager.default.removeItem(at: projectToBuild) } }

        _ = try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["pkg_build", projectToBuild.path, outputDir.path],
            onOutput: onOutput
        )

        if let contentID = gp4.contentID {
            let produced = outputDir.appendingPathComponent("\(contentID).pkg")
            guard FileManager.default.fileExists(atPath: produced.path) else {
                throw PkgToolError.pkgNotProduced(produced.lastPathComponent)
            }
            return produced
        }
        guard let newest = Self.newestPkg(in: outputDir) else {
            throw PkgToolError.pkgNotProduced("a .pkg file")
        }
        return newest
    }

    // MARK: - PKG → GP4

    /// Unpacks a PKG into `outputDir` as a GP4 project plus all of its files, and
    /// returns the generated project file.
    ///
    /// A passcode is only needed for PKGs that are not fake/debug packages.
    @discardableResult
    func makeProject(
        pkg: URL,
        outputDir: URL,
        passcode: String? = nil,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> URL {
        try Self.requireRosetta()
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        var arguments = ["pkg_makegp4"]
        if let passcode, !passcode.isEmpty {
            arguments += ["--passcode", passcode]
        }
        arguments += [pkg.path, outputDir.path]

        _ = try await ToolRunner.run(
            executableURL: executableURL,
            arguments: arguments,
            onOutput: onOutput
        )

        let produced = outputDir.appendingPathComponent(Self.generatedProjectName)
        guard FileManager.default.fileExists(atPath: produced.path) else {
            throw PkgToolError.projectNotProduced(outputDir)
        }
        return produced
    }

    // MARK: - Output location helpers

    /// PKGs land in a directory, not at a path we pick — the name comes from the
    /// project's content ID.
    static func buildOutputDir(for project: URL, outputDir: URL?) -> URL {
        outputDir ?? project.deletingLastPathComponent()
    }

    /// Unpacking writes a whole project tree, so give each PKG its own folder.
    static func projectOutputDir(for pkg: URL, outputDir: URL?) -> URL {
        let parent = outputDir ?? pkg.deletingLastPathComponent()
        return parent.appendingPathComponent(pkg.deletingPathExtension().lastPathComponent)
    }

    private static func newestPkg(in dir: URL) -> URL? {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        return contents
            .filter { $0.pathExtension.lowercased() == "pkg" }
            .max { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da < db
            }
    }

    // MARK: - Rosetta

    private static func requireRosetta() throws {
        guard isAppleSilicon, !rosettaInstalled() else { return }
        throw PkgToolError.rosettaMissing
    }

    static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 else { return false }
        return value == 1
    }

    static func rosettaInstalled() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
            || fm.fileExists(atPath: "/usr/libexec/rosetta/oahd")
    }
}

// MARK: - GP4 parsing and path normalisation

/// A GP4 project file, kept as text so rewriting it preserves everything we do
/// not understand.
///
/// GP4s are XML written by Windows tooling, so their `orig_path` attributes use
/// backslashes — and sometimes absolute `C:\...` paths from the machine that made
/// them. PkgTool takes those literally and dies with an unhandled .NET
/// FileNotFoundException on macOS, so they are rewritten before building.
struct Gp4Document {
    let url: URL
    let text: String

    init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else { return nil }
        guard text.contains("<psproject") else { return nil }
        self.url = url
        self.text = text
    }

    var contentID: String? {
        Self.attribute("content_id", in: text)
    }

    /// Returns a project file that PkgTool can build from: the original when its
    /// paths are already usable on macOS, otherwise a rewritten copy placed beside
    /// it (paths are resolved relative to the GP4's own directory).
    func materializedForBuilding(onOutput: @Sendable (String) -> Void) throws -> URL {
        let dir = url.deletingLastPathComponent()
        let (rewritten, changed) = Self.normalizingFilePaths(in: text, projectDir: dir)
        guard changed else { return url }

        onOutput("Rewriting Windows-style file paths in \(url.lastPathComponent) for macOS…")
        let copy = dir.appendingPathComponent(".macman-\(UUID().uuidString).gp4")
        try rewritten.write(to: copy, atomically: true, encoding: .utf8)
        return copy
    }

    // MARK: - Rewriting

    private static let fileElement = try! NSRegularExpression(pattern: "<file\\b[^>]*>")

    /// Rewrites the `orig_path` of every `<file>` entry into something resolvable
    /// on macOS. Falls back to the entry's `targ_path` when the original points at
    /// an absolute Windows location that cannot exist here — that mirrors what
    /// PkgTool itself does for entries with no `orig_path` at all.
    static func normalizingFilePaths(in text: String, projectDir: URL) -> (String, Bool) {
        let ns = text as NSString
        var result = text
        var changed = false

        // Replace from the back so earlier ranges stay valid.
        let matches = fileElement.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            let element = ns.substring(with: match.range)
            guard let (valueRange, orig) = attributeValue("orig_path", in: element) else { continue }

            var replacement = orig.replacingOccurrences(of: "\\", with: "/")
            if isUnusable(replacement, relativeTo: projectDir),
               let targ = attributeValue("targ_path", in: element)?.value {
                replacement = targ
            }
            guard replacement != orig else { continue }

            let updated = (element as NSString)
                .replacingCharacters(in: valueRange, with: escapingXml(replacement))
            result = (result as NSString).replacingCharacters(in: match.range, with: updated)
            changed = true
        }
        return (result, changed)
    }

    /// True for paths that cannot resolve on this machine: absolute Windows paths,
    /// UNC paths, and anything that simply is not there relative to the project.
    private static func isUnusable(_ path: String, relativeTo projectDir: URL) -> Bool {
        if path.hasPrefix("//") { return true }
        if path.count > 1, path[path.index(path.startIndex, offsetBy: 1)] == ":" { return true }
        let resolved = path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : projectDir.appendingPathComponent(path)
        return !FileManager.default.fileExists(atPath: resolved.path)
    }

    static func attribute(_ name: String, in element: String) -> String? {
        attributeValue(name, in: element)?.value
    }

    /// The unescaped value of an attribute plus the range it occupies, so callers
    /// can rewrite it in place without re-finding it by string matching.
    private static func attributeValue(_ name: String, in element: String) -> (range: NSRange, value: String)? {
        guard let regex = try? NSRegularExpression(pattern: "\\b\(name)\\s*=\\s*\"([^\"]*)\"") else {
            return nil
        }
        let ns = element as NSString
        guard let match = regex.firstMatch(in: element, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        let valueRange = match.range(at: 1)
        return (valueRange, unescapingXml(ns.substring(with: valueRange)))
    }

    private static func escapingXml(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func unescapingXml(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
