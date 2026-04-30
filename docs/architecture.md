# MacMan — Architecture

## Overview

MacMan is a macOS-only SwiftUI utility that wraps open-source CLI tools for game disc conversion and ROM patching. The app is intentionally thin: it delegates all heavy computation to external binaries and presents progress and output in a clean native UI.

---

## Directory Structure

```
MacMan/
├── Core/               # Infrastructure (process execution, tool detection, job queue)
├── Tools/              # One struct per external tool, wrapping CLI arguments
├── Views/              # SwiftUI views; one per conversion mode
├── Resources/          # Bundled binaries (e.g. maxcso)
└── MacManApp.swift     # App entry point
docs/                   # Documentation (you are here)
```

---

## Architectural Decisions

### SwiftUI + AppKit Hybrid

All UI is written in SwiftUI using modern macOS features (NavigationSplitView, @MainActor, async/await). AppKit is used only at the boundary where SwiftUI has no equivalent: `NSOpenPanel`/`NSSavePanel` for file pickers and `NSWorkspace` for revealing files in Finder.

### MVVM-like Pattern

- **Model** — Tool definitions (`ManagedTool`), job state (`ConversionJob`), operation enums (e.g. `CHDManOperation`)
- **ViewModel** — `ToolDetector: ObservableObject` owns tool state and drives installation. Individual conversion views manage their own local state via `@State`.
- **View** — SwiftUI views bind to the detector and local state; no business logic lives in views beyond UI coordination.

### Shared ToolDetector

`ContentView` holds a single `@StateObject ToolDetector` that is passed down to all conversion views as `@ObservedObject`. This means tool availability is resolved once per session and all views react to the same install/refresh events.

### Process Execution via ToolRunner

All external process calls go through `ToolRunner.run()`. It wraps `Foundation.Process` with `Pipe` for stdout/stderr and exposes a single `async throws` call that:

1. Streams each output line via an `onOutput` callback (for live log display)
2. Returns a `ToolOutput` struct on completion
3. Throws `ToolRunnerError.processFailed` on non-zero exit

This means every tool wrapper is just an argument builder — it never touches `Process` directly.

### Tool Detection Priority

`ToolDetector` resolves each tool's executable in this order:

1. App bundle `Resources/Binaries/` (bundled pre-built binaries)
2. `~/Library/Application Support/MacMan/bin` (locally built or user-installed)
3. Tool-specific hints (e.g. `DolphinTool.app` bundle path for `dolphin-tool`)
4. Homebrew prefixes (`/opt/homebrew/bin`, `/usr/local/bin`)
5. PATH via `which`

### Installation Methods

Tools that cannot be bundled are handled by one of four strategies defined in `InstallMethod`:

| Method | Used for |
|---|---|
| `.brew(formula)` | chdman, xdelta3, ecm |
| `.buildFromSource(deps, repo, binaryName)` | Tools requiring compilation |
| `.downloadJar(url, jarName)` | JWUDTool (Java, Wii U) |
| `.downloadApp(url, hint)` | Dolphin (user installs the .app) |
| `.notAvailableOnMac` | Graceful degradation |

### Job Queue

`JobQueue` processes `ConversionJob` entries one at a time via `processNext()`. Jobs hold their own `@Published status` and `@Published log`, so each job's progress is independently observable. This is wired to per-view progress bars and log panels.

### File Naming Convention

Tool wrapper structs expose a static `outputURL(for:outputDir:)` helper that computes the output file URL from the input URL, deriving the name and substituting the extension. Views call this to pre-fill the output path before running the job.

---

## Module Reference

### Core/ToolRunner.swift

Low-level process execution. No knowledge of specific tools.

```swift
enum ToolRunnerError: Error {
    case toolNotFound
    case processFailed(code: Int32, stderr: String)
}

struct ToolOutput {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    var succeeded: Bool
}

class ToolRunner {
    static func run(
        _ executableURL: URL,
        arguments: [String],
        currentDirectory: URL? = nil,
        onOutput: ((String) -> Void)? = nil
    ) async throws -> ToolOutput

    static func resolveExecutable(
        _ name: String,
        hints: [URL] = []
    ) -> URL?
}
```

### Core/ToolDetector.swift

Tool lifecycle management. Publishes tool state to the rest of the app.

```swift
enum ToolStatus {
    case found(URL)
    case missing
    case installing
    case installFailed(String)
}

enum InstallMethod {
    case brew(formula: String)
    case buildFromSource(deps: [String], repo: String, binaryName: String)
    case downloadApp(url: String, hint: URL?)
    case downloadJar(url: String, jarName: String)
    case notAvailableOnMac
}

struct ManagedTool: Identifiable {
    let id: String
    let name: String
    let description: String
    let installMethod: InstallMethod
    var status: ToolStatus
    var isAvailable: Bool
    var executableURL: URL?
}

@MainActor
class ToolDetector: ObservableObject {
    @Published var tools: [ManagedTool]
    @Published var installLogs: [String: [String]]

    static let binDir: URL  // ~/Library/Application Support/MacMan/bin

    func refresh()
    func install(toolID: String) async
    func uninstall(toolID: String)
    func tool(id: String) -> ManagedTool?
}
```

### Core/ConversionJob.swift

Job tracking and sequential execution queue.

```swift
enum JobStatus {
    case queued
    case running(progress: Double)
    case done
    case failed(String)

    var label: String
    var isFinished: Bool
}

@MainActor
class ConversionJob: ObservableObject, Identifiable {
    let id: UUID
    let inputURL: URL
    let outputURL: URL
    let toolID: String
    let description: String
    @Published var status: JobStatus
    @Published var log: [String]

    func appendLog(_ line: String)
}

@MainActor
class JobQueue: ObservableObject {
    @Published var jobs: [ConversionJob]

    func enqueue(_ job: ConversionJob)
    func clear()
    // private:
    func processNext()
}
```

---

### Tools/CHDMan.swift

Wraps `chdman` for CHD compression and extraction.

```swift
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
        _ operation: CHDManOperation,
        onOutput: ((String) -> Void)? = nil
    ) async throws -> ToolOutput

    static func outputURL(for input: URL, outputDir: URL? = nil) -> URL
}
```

### Tools/DolphinTool.swift

Wraps `dolphin-tool` for GameCube/Wii disc conversion.

```swift
enum RVZFormat: String, CaseIterable {
    case rvz, gcz, wia
}

enum CompressionType: String, CaseIterable {
    case zstd, lzma, lzma2, none
}

struct DolphinTool {
    let executableURL: URL

    func convert(
        input: URL,
        output: URL,
        format: RVZFormat,
        compression: CompressionType = .zstd,
        compressionLevel: Int = 5,
        onOutput: ((String) -> Void)? = nil
    ) async throws -> ToolOutput

    func verify(
        input: URL,
        onOutput: ((String) -> Void)? = nil
    ) async throws -> ToolOutput

    func header(
        input: URL,
        onOutput: ((String) -> Void)? = nil
    ) async throws -> ToolOutput

    static func outputURL(for input: URL, format: RVZFormat, outputDir: URL? = nil) -> URL
}
```

### Tools/MaxCSO.swift

Wraps `maxcso` for PSP CSO/ZSO compression.

```swift
struct MaxCSOTool {
    let executableURL: URL

    func compress(
        input: URL,
        output: URL,
        level: Int = 9,
        onOutput: ((String) -> Void)? = nil
    ) async throws -> ToolOutput

    func decompress(
        input: URL,
        output: URL,
        onOutput: ((String) -> Void)? = nil
    ) async throws -> ToolOutput

    static func outputURL(for input: URL, decompress: Bool, outputDir: URL? = nil) -> URL
}
```

### Tools/Patcher.swift

Wraps `xdelta3` and `flips` for ROM patching. `PatchFormat.requiredToolID` exposes which tool wrapper handles a given patch format, so `PatchView` routes IPS/BPS through Flips and XDelta through xdelta3.

```swift
enum PatchFormat: String, CaseIterable {
    case xdelta
    case ips
    case bps

    var fileExtensions: [String]
    var requiredToolID: String  // "xdelta3" or "flips"
}

struct XDeltaTool {
    let executableURL: URL
    func apply(patch: URL, source: URL, output: URL, onOutput: ...) async throws -> ToolOutput
    func create(source: URL, target: URL, output: URL, onOutput: ...) async throws -> ToolOutput
}

struct FlipsTool {
    let executableURL: URL
    func apply(patch: URL, source: URL, output: URL, onOutput: ...) async throws -> ToolOutput
    func create(source: URL, target: URL, output: URL, format: PatchFormat, onOutput: ...) async throws -> ToolOutput
}
```

### Tools/EcmTool.swift

Wraps `ecm` and `unecm` for PS1 BIN compression. Built from a single `ecm` URL via `EcmTool.from(ecmURL:)`, which locates the `unecm` companion in the same directory (handles both naming conventions: `unecm` and `ecm-uncompress`).

```swift
struct EcmTool {
    let ecmURL: URL
    let unecmURL: URL

    func compress(input: URL, output: URL, onOutput: ...) async throws -> ToolOutput
    func decompress(input: URL, output: URL, onOutput: ...) async throws -> ToolOutput

    static func outputURL(for input: URL, decompress: Bool, outputDir: URL?) -> URL
    static func from(ecmURL: URL) -> EcmTool?
}
```

### Tools/WitTool.swift

Wraps `wit` (Wiimms ISO Tools) for GameCube/Wii image conversion between ISO, WBFS, CISO, and WDF, with optional FAT32-friendly splitting.

```swift
enum WitFormat: String, CaseIterable {
    case iso, wbfs, ciso, wdf
    var fileExtension: String
}

struct WitTool {
    let executableURL: URL

    func convert(input: URL, output: URL, format: WitFormat, split: Bool = false, onOutput: ...) async throws -> ToolOutput
    func verify(input: URL, onOutput: ...) async throws -> ToolOutput

    static func outputURL(for input: URL, format: WitFormat, outputDir: URL?) -> URL
}
```

### Tools/NKitTool.swift

Wraps `NKit.exe` (GameCube/Wii preservation format) running under Mono. The user manually downloads `NKit.exe` into `~/Library/Application Support/MacMan/bin/`; the wrapper invokes `mono NKit.exe …` via `ToolRunner`. ToolDetector special-cases the detection (looks for `NKit.exe` instead of an executable named `nkit`).

```swift
enum NKitOperation {
    case convertToNKit(input: URL)
    case recoverToISO(input: URL)
    case verify(input: URL)
}

struct NKitTool {
    let monoURL: URL
    let exeURL: URL

    func run(operation: NKitOperation, onOutput: ...) async throws -> ToolOutput

    static func findMono() -> URL?
    static func expectedOutputURL(for input: URL, operation: NKitOperation) -> URL
}
```

### Tools/RomVerifier.swift

Pure-Swift ROM hashing and DAT matching — no external tool needed. Streams files in 1 MiB chunks so multi-gigabyte ISOs hash without loading into memory. Hashing runs on a detached priority-userInitiated task. CRC32 is implemented in Swift via a precomputed table; MD5 and SHA-1 use `CryptoKit`.

```swift
struct RomHashes: Equatable {
    let crc32: String
    let md5: String
    let sha1: String
}

struct DATEntry: Identifiable {
    let id: UUID
    let gameName: String
    let romName: String
    let size: UInt64?
    let crc32: String?
    let md5: String?
    let sha1: String?
}

struct DATFile {
    let header: String
    let entries: [DATEntry]

    func match(_ hashes: RomHashes) -> DATEntry?  // SHA-1 → MD5 → CRC32
}

enum RomVerifier {
    static func hash(url: URL, onProgress: ((Double) -> Void) = ...) async throws -> RomHashes
    static func parseDAT(url: URL) throws -> DATFile
}

struct CRC32 {
    mutating func update(bytes: UnsafePointer<UInt8>, count: Int)
    var finalValue: UInt32
}
```

### Tools/WiiUTool.swift

Wraps `JWUDTool` (Java) for Wii U WUD/WUX operations.

```swift
enum WiiUOperation {
    case compress(input: URL, output: URL)
    case decompress(input: URL, output: URL)
    case extractAll(input: URL, outputDir: URL)
    case extractContent(input: URL, outputDir: URL)
    case extractTicket(input: URL, outputDir: URL)
    case extractHashes(input: URL, outputDir: URL)
    case decryptPartition(input: URL, output: URL)
    case verify(input: URL)
    case compare(input1: URL, input2: URL)
}

struct WiiUTool {
    let javaURL: URL
    let jarURL: URL
    let commonKeyURL: URL?
    let gameKeyURL: URL?

    func run(
        _ operation: WiiUOperation,
        onOutput: ((String) -> Void)? = nil
    ) async throws -> ToolOutput

    static func findJava() -> URL?
    static func jarURL() -> URL?
}
```

---

### Views/ContentView.swift

Root view. Owns `ToolDetector` and renders the sidebar navigation.

```swift
enum SidebarItem: String, CaseIterable, Identifiable {
    case chd, rvz, nkit, wbfs, wiiu, cso, ecm, patch, verify, toolStatus

    var icon: String       // SF Symbols name
    var subtitle: String
}

struct ContentView: View {
    @StateObject var detector: ToolDetector
    @State var selection: SidebarItem
}
```

### Views/DropZoneView.swift

Reusable drag-and-drop file input component.

```swift
struct DropZoneView: View {
    let acceptedExtensions: [String]
    let onDrop: ([URL]) -> Void
    @Binding var droppedURLs: [URL]
}
```

### Views/ConversionLogView.swift

Collapsible, auto-scrolling log display. Error lines prefixed with `[err]` render in red.

```swift
struct ConversionLogView: View {
    let lines: [String]
}
```

### Views/ToolStatusView.swift

Displays all `ManagedTool` entries from `ToolDetector` with status icons and action buttons (Install / Build / Download / Uninstall).

---

## Adding a New Tool

1. **Tool wrapper** — Create `MacMan/Tools/MyTool.swift` with an operation enum and a struct mirroring existing tool wrappers.
2. **ToolDetector** — Add a `ManagedTool` entry in `ToolDetector.makeDefaultTools()` with the correct `InstallMethod`.
3. **Conversion view** — Create `MacMan/Views/MyToolView.swift` following the pattern of existing views (DropZoneView, log, progress, missing-tool banner).
4. **Sidebar** — Add a case to `SidebarItem` and wire it in `ContentView`.
5. **Xcode project** — Add both new files to the target in `project.pbxproj`.
