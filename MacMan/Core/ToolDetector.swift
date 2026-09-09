import Foundation
import Combine

enum ToolStatus {
    case found(URL)
    case missing
    case installing
    case installFailed(String)
}

enum InstallMethod {
    case brew(formula: String)
    case buildFromSource(deps: [String], repo: String, binaryName: String)
    case downloadApp(url: String, hint: String)
    case downloadJar(url: String, jarName: String)
    // Downloads a zip archive and pulls a single executable out of it.
    case downloadZip(url: String, binaryName: String)
    // Downloads a single executable that is published unarchived.
    case downloadBinary(url: String, binaryName: String)
    // Ships inside the app bundle (Resources/Binaries) — no install step needed.
    case bundled
    case notAvailableOnMac
}

struct ManagedTool: Identifiable {
    let id: String
    let displayName: String
    let description: String
    let installMethod: InstallMethod
    var status: ToolStatus = .missing

    var isAvailable: Bool {
        if case .found = status { return true }
        return false
    }

    var executableURL: URL? {
        if case .found(let url) = status { return url }
        return nil
    }
}

@MainActor
final class ToolDetector: ObservableObject {
    @Published private(set) var tools: [ManagedTool] = ToolDetector.makeDefaultTools()
    @Published private(set) var installLogs: [String: [String]] = [:]

    nonisolated static let binDir: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("MacMan/bin")
    }()

    func refresh() {
        // Detection touches the filesystem and may shell out to `which`, so run it
        // off the main actor and apply the results back on the main thread. Tools
        // currently installing are left untouched.
        let snapshot = tools
        Task.detached(priority: .utility) { [weak self] in
            var results: [(id: String, status: ToolStatus)] = []
            for tool in snapshot {
                if case .installing = tool.status { continue }
                results.append((tool.id, ToolDetector.detect(tool: tool)))
            }
            await self?.applyDetection(results)
        }
    }

    private func applyDetection(_ results: [(id: String, status: ToolStatus)]) {
        for result in results {
            guard let idx = tools.firstIndex(where: { $0.id == result.id }) else { continue }
            // A tool may have started installing after the snapshot was taken.
            if case .installing = tools[idx].status { continue }
            tools[idx].status = result.status
        }
    }

    func tool(id: String) -> ManagedTool? {
        tools.first { $0.id == id }
    }

    func uninstall(toolID: String) {
        guard let idx = tools.firstIndex(where: { $0.id == toolID }) else { return }
        let tool = tools[idx]
        guard tool.isAvailable else { return }

        tools[idx].status = .installing
        installLogs[toolID] = []

        let method = tool.installMethod
        Task {
            do {
                switch method {
                case .buildFromSource(_, _, let binaryName):
                    let dst = ToolDetector.binDir.appendingPathComponent(binaryName)
                    try FileManager.default.removeItem(at: dst)
                    await MainActor.run {
                        self.installLogs[toolID, default: []].append("✓ Removed \(dst.path)")
                        self.tools[idx].status = ToolDetector.detect(tool: self.tools[idx])
                    }
                case .downloadJar(_, let fileName), .downloadZip(_, let fileName),
                     .downloadBinary(_, let fileName):
                    let dst = ToolDetector.binDir.appendingPathComponent(fileName)
                    try FileManager.default.removeItem(at: dst)
                    await MainActor.run {
                        self.installLogs[toolID, default: []].append("✓ Removed \(dst.path)")
                        self.tools[idx].status = ToolDetector.detect(tool: self.tools[idx])
                    }
                case .brew(let formula):
                    try await runBrew(args: ["uninstall", formula], toolID: toolID)
                    await MainActor.run {
                        self.tools[idx].status = ToolDetector.detect(tool: self.tools[idx])
                    }
                case .downloadApp where tool.id == "nkit":
                    let dst = ToolDetector.binDir.appendingPathComponent(NKitTool.markerExecutable)
                    try FileManager.default.removeItem(at: dst)
                    await MainActor.run {
                        self.installLogs[toolID, default: []].append("✓ Removed \(dst.path)")
                        self.tools[idx].status = ToolDetector.detect(tool: self.tools[idx])
                    }
                default:
                    await MainActor.run {
                        self.tools[idx].status = ToolDetector.detect(tool: self.tools[idx])
                    }
                }
            } catch {
                await MainActor.run {
                    self.installLogs[toolID, default: []].append("Failed: \(error.localizedDescription)")
                    self.tools[idx].status = ToolDetector.detect(tool: self.tools[idx])
                }
            }
        }
    }

    func install(toolID: String) {
        guard let idx = tools.firstIndex(where: { $0.id == toolID }) else { return }
        tools[idx].status = .installing
        installLogs[toolID] = []

        let method = tools[idx].installMethod
        Task {
            do {
                switch method {
                case .brew(let formula):
                    try await runBrew(args: ["install", formula], toolID: toolID)
                case .buildFromSource(let deps, let repo, let binaryName):
                    try await buildFromSource(deps: deps, repo: repo, binaryName: binaryName, toolID: toolID)
                case .downloadJar(let url, let jarName):
                    try await downloadJar(urlString: url, jarName: jarName, toolID: toolID)
                case .downloadZip(let url, let binaryName):
                    try await downloadZippedBinary(urlString: url, binaryName: binaryName, toolID: toolID)
                case .downloadBinary(let url, let binaryName):
                    try await downloadBareBinary(urlString: url, binaryName: binaryName, toolID: toolID)
                default:
                    break
                }
                await MainActor.run {
                    self.tools[idx].status = ToolDetector.detect(tool: self.tools[idx])
                }
            } catch {
                await MainActor.run {
                    self.tools[idx].status = .installFailed(error.localizedDescription)
                    self.installLogs[toolID, default: []].append("Failed: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Private install steps

    private func downloadJar(urlString: String, jarName: String, toolID: String) async throws {
        let appendLog: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor [weak self] in
                self?.installLogs[toolID, default: []].append(line)
            }
        }
        appendLog("→ Downloading \(jarName)…")
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }
        let (tmpURL, _) = try await URLSession.shared.download(from: url)
        let binDir = ToolDetector.binDir
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let dst = binDir.appendingPathComponent(jarName)
        try? FileManager.default.removeItem(at: dst)
        try FileManager.default.moveItem(at: tmpURL, to: dst)
        appendLog("✓ Installed to \(dst.path)")
    }

    /// Places a freshly downloaded executable in the MacMan bin directory and
    /// makes it runnable. The quarantine flag inherited from the download is
    /// cleared, or Gatekeeper would block the helper the first time it is spawned.
    private func installExecutable(from src: URL, named binaryName: String, move: Bool) async throws -> URL {
        let fm = FileManager.default
        let binDir = ToolDetector.binDir
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        let dst = binDir.appendingPathComponent(binaryName)
        try? fm.removeItem(at: dst)
        if move {
            try fm.moveItem(at: src, to: dst)
        } else {
            try fm.copyItem(at: src, to: dst)
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)
        _ = try? await ToolRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/xattr"),
            arguments: ["-c", dst.path]
        )
        return dst
    }

    /// Installs a single executable that upstream publishes without an archive
    /// around it.
    private func downloadBareBinary(urlString: String, binaryName: String, toolID: String) async throws {
        let appendLog: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor [weak self] in
                self?.installLogs[toolID, default: []].append(line)
            }
        }
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }

        appendLog("→ Downloading \(binaryName)…")
        let (tmpURL, response) = try await URLSession.shared.download(from: url)
        // A 404 from a moved release asset still downloads a body, which would
        // otherwise be installed as a broken executable.
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: tmpURL)
            throw NSError(domain: "MacMan.download", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Download failed with HTTP \(http.statusCode)"
            ])
        }

        let dst = try await installExecutable(from: tmpURL, named: binaryName, move: true)
        appendLog("✓ Installed to \(dst.path)")
    }

    /// Downloads a zip archive and installs the single executable named
    /// `binaryName` from it into the MacMan bin directory.
    private func downloadZippedBinary(urlString: String, binaryName: String, toolID: String) async throws {
        let appendLog: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor [weak self] in
                self?.installLogs[toolID, default: []].append(line)
            }
        }
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }

        appendLog("→ Downloading \(binaryName)…")
        let (tmpURL, _) = try await URLSession.shared.download(from: url)

        let fm = FileManager.default
        let unzipDir = fm.temporaryDirectory.appendingPathComponent("MacMan-unzip-\(toolID)")
        try? fm.removeItem(at: unzipDir)
        try fm.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: unzipDir) }

        // URLSession hands back an extension-less temp file; `unzip` wants a path
        // it can recognise, so give the archive one before extracting.
        let archive = unzipDir.appendingPathComponent("download.zip")
        try fm.moveItem(at: tmpURL, to: archive)

        appendLog("→ Extracting…")
        try await ToolRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/unzip"),
            arguments: ["-o", "-q", archive.path, "-d", unzipDir.path],
            onOutput: appendLog
        )

        guard let src = Self.locateFile(named: binaryName, under: unzipDir) else {
            throw NSError(domain: "MacMan.download", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Downloaded archive did not contain '\(binaryName)'"
            ])
        }

        let dst = try await installExecutable(from: src, named: binaryName, move: false)
        appendLog("✓ Installed to \(dst.path)")
    }

    private static func locateFile(named name: String, under root: URL) -> URL? {
        let direct = root.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
        for case let url as URL in enumerator where url.lastPathComponent == name {
            return url
        }
        return nil
    }

    private func runBrew(args: [String], toolID: String) async throws {
        try await ToolRunner.run(
            executableURL: URL(fileURLWithPath: Self.brewPath()),
            arguments: args
        ) { [weak self] line in
            Task { @MainActor [weak self] in
                self?.installLogs[toolID, default: []].append(line)
            }
        }
    }

    private func buildFromSource(deps: [String], repo: String, binaryName: String, toolID: String) async throws {
        let appendLog: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor [weak self] in
                self?.installLogs[toolID, default: []].append(line)
            }
        }

        // 1. Install brew deps
        if !deps.isEmpty {
            appendLog("→ Installing dependencies: \(deps.joined(separator: ", "))")
            try await runBrew(args: ["install"] + deps, toolID: toolID)
        }

        // 2. Clone into a temp directory
        let buildDir = FileManager.default.temporaryDirectory.appendingPathComponent("MacMan-build-\(toolID)")
        try? FileManager.default.removeItem(at: buildDir)
        appendLog("→ Cloning \(repo)…")
        try await ToolRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/git"),
            arguments: ["clone", "--depth=1", repo, buildDir.path],
            onOutput: appendLog
        )

        // 3. Build
        appendLog("→ Building…")
        try await ToolRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/make"),
            arguments: [],
            currentDirectory: buildDir,
            onOutput: appendLog
        )

        // 4. Locate the built binary and copy it to the MacMan bin dir. Build
        // systems put the product in different places (repo root, ./bin, …), so
        // check the common spots and fall back to a recursive search.
        let binDir = ToolDetector.binDir
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        guard let src = Self.locateBuiltBinary(named: binaryName, under: buildDir) else {
            throw NSError(domain: "MacMan.build", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Build succeeded but '\(binaryName)' was not found under \(buildDir.path)"
            ])
        }
        let dst = binDir.appendingPathComponent(binaryName)
        try? FileManager.default.removeItem(at: dst)
        try FileManager.default.copyItem(at: src, to: dst)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)
        appendLog("✓ Installed to \(dst.path)")
    }

    /// Find a freshly built executable named `name` somewhere under `root`,
    /// preferring the conventional locations before scanning the whole tree.
    private static func locateBuiltBinary(named name: String, under root: URL) -> URL? {
        let fm = FileManager.default
        let preferred = [
            root.appendingPathComponent(name),
            root.appendingPathComponent("bin").appendingPathComponent(name),
            root.appendingPathComponent("build").appendingPathComponent(name),
        ]
        if let hit = preferred.first(where: { fm.isExecutableFile(atPath: $0.path) }) {
            return hit
        }
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
        for case let url as URL in enumerator where url.lastPathComponent == name {
            if fm.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    // MARK: - Detection

    nonisolated private static func detect(tool: ManagedTool) -> ToolStatus {
        // JAR tools use a different detection path
        if case .downloadJar(_, let jarName) = tool.installMethod {
            let jar = ToolDetector.binDir.appendingPathComponent(jarName)
            if FileManager.default.fileExists(atPath: jar.path) {
                return .found(jar)
            }
            return .missing
        }

        // Downloaded binaries are stored under their own name in bin, which does
        // not have to match the tool id.
        if case .downloadZip(_, let binaryName) = tool.installMethod {
            return downloadedBinaryStatus(named: binaryName)
        }
        if case .downloadBinary(_, let binaryName) = tool.installMethod {
            return downloadedBinaryStatus(named: binaryName)
        }

        // NKit v1 ships several .exe front-ends (there is no single NKit.exe) and
        // runs under Mono — look for the marker executable in bin.
        if tool.id == "nkit" {
            let exe = ToolDetector.binDir.appendingPathComponent(NKitTool.markerExecutable)
            if FileManager.default.fileExists(atPath: exe.path) {
                return .found(exe)
            }
            return .missing
        }

        // 1. Bundled binary in app Resources
        if let bundled = bundledBinary(named: tool.id) { return .found(bundled) }

        // 2. Binary built and stored in MacMan support dir
        let localBin = ToolDetector.binDir.appendingPathComponent(tool.id)
        if FileManager.default.isExecutableFile(atPath: localBin.path) {
            return .found(localBin)
        }

        // 3. Tool-specific hints (e.g. inside another app bundle)
        let hints: [String]
        switch tool.id {
        case "dolphin-tool":
            // Dolphin's macOS bundle ships the CLI as `Contents/MacOS/dolphin-tool`
            // (lowercase, hyphenated). Older/other builds used the CamelCase
            // `DolphinTool`, so check both in the standard install locations.
            let appBundles = [
                "/Applications/Dolphin.app",
                "\(NSHomeDirectory())/Applications/Dolphin.app",
            ]
            hints = appBundles.flatMap { bundle in
                [
                    "\(bundle)/Contents/MacOS/dolphin-tool",
                    "\(bundle)/Contents/MacOS/DolphinTool",
                ]
            }
        default:
            hints = []
        }

        if let url = ToolRunner.resolveExecutable(name: tool.id, hints: hints) {
            return .found(url)
        }
        return .missing
    }

    nonisolated private static func downloadedBinaryStatus(named name: String) -> ToolStatus {
        let binary = ToolDetector.binDir.appendingPathComponent(name)
        if FileManager.default.isExecutableFile(atPath: binary.path) {
            return .found(binary)
        }
        return .missing
    }

    nonisolated private static func bundledBinary(named name: String) -> URL? {
        guard let url = Bundle.main.url(forResource: name, withExtension: nil,
                                        subdirectory: "Binaries") else { return nil }
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    nonisolated private static func brewPath() -> String {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            .first { FileManager.default.fileExists(atPath: $0) } ?? "/opt/homebrew/bin/brew"
    }

    // MARK: - Tool definitions

    private static func makeDefaultTools() -> [ManagedTool] {
        [
            ManagedTool(
                id: "chdman",
                displayName: "chdman",
                description: "Compress PS1, PS2, Dreamcast, Saturn, Sega CD disc images into CHD format",
                installMethod: .brew(formula: "rom-tools")
            ),
            ManagedTool(
                id: "dolphin-tool",
                displayName: "DolphinTool",
                description: "Convert GameCube and Wii ISOs to RVZ, GCZ, or WIA format",
                installMethod: .downloadApp(
                    url: "https://dolphin-emu.org/download/",
                    hint: "DolphinTool is included inside Dolphin.app — download and install Dolphin, then refresh."
                )
            ),
            ManagedTool(
                id: "maxcso",
                displayName: "maxcso",
                description: "Compress PSP and PS2 ISOs to CSO/ZSO format",
                installMethod: .buildFromSource(
                    deps: ["libuv", "lz4", "libdeflate"],
                    repo: "https://github.com/unknownbrackets/maxcso",
                    binaryName: "maxcso"
                )
            ),
            ManagedTool(
                id: "xdelta3",
                displayName: "xdelta3",
                description: "Apply and create XDelta ROM patches",
                installMethod: .brew(formula: "xdelta")
            ),
            ManagedTool(
                id: "ecm",
                displayName: "ecm / unecm",
                description: "Decompress ECM-encoded PS1 disc images to BIN",
                // The Homebrew `ecm` formula was disabled/removed from core in 2025,
                // so the tools ship bundled in Resources/Binaries instead.
                installMethod: .bundled
            ),
            ManagedTool(
                id: "flips",
                displayName: "Flips",
                description: "Apply IPS and BPS ROM patches (Floating IPS)",
                installMethod: .buildFromSource(
                    deps: [],
                    repo: "https://github.com/Alcaro/Flips",
                    binaryName: "flips"
                )
            ),
            ManagedTool(
                id: "wit",
                displayName: "wit (Wiimms ISO Tools)",
                description: "Convert and split GameCube/Wii ISO ↔ WBFS ↔ CISO ↔ WDF",
                // wiimms-iso-tools does not build cleanly on Apple Silicon (its build
                // helper fails to link with arm64 alignment errors) and has no Homebrew
                // formula, so an x86_64 build ships bundled and runs under Rosetta 2.
                installMethod: .bundled
            ),
            ManagedTool(
                id: "nkit",
                displayName: "NKit",
                description: "Convert GameCube/Wii images to NKit lossless preservation format (requires Mono)",
                installMethod: .downloadApp(
                    url: "https://github.com/Nanook/NKitv1",
                    hint: "NKit has no single-file CLI. Place the NKit v1 command-line tools (ConvertToNKit.exe, ConvertToISO.exe, NKit.dll + NKit.dll.config, SharpCompress.dll) together in ~/Library/Application Support/MacMan/bin. Requires Mono (brew install mono)."
                )
            ),
            ManagedTool(
                id: "jwudtool",
                displayName: "JWUDTool",
                description: "Convert Wii U WUD/WUX images — compress, decompress, extract, decrypt (requires Java)",
                installMethod: .downloadJar(
                    url: "https://github.com/Maschell/JWUDTool/releases/download/0.4/JWUDTool-0.4.jar",
                    jarName: "JWUDTool.jar"
                )
            ),
            ManagedTool(
                id: "pkgtool",
                displayName: "PkgTool (LibOrbisPkg)",
                description: "Build PS4 PKG files from GP4 projects and unpack PKGs back into GP4 projects",
                // Upstream only publishes an x86_64 build, which runs under Rosetta 2
                // on Apple Silicon. It is ~73 MB unpacked, so it is fetched on demand
                // rather than bundled.
                installMethod: .downloadZip(
                    url: PkgTool.downloadURL,
                    binaryName: PkgTool.binaryName
                )
            ),
            ManagedTool(
                id: "nsz",
                displayName: "nsz",
                description: "Compress Nintendo Switch NSP/XCI dumps to NSZ/XCZ and back (Apple Silicon only, requires your own prod.keys)",
                // Upstream publishes one unarchived arm64 macOS binary and nothing
                // for Intel, so it is downloaded as-is rather than bundled.
                installMethod: .downloadBinary(
                    url: NszTool.downloadURL,
                    binaryName: NszTool.binaryName
                )
            ),
        ]
    }
}
