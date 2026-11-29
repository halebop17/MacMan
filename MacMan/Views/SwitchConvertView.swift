import SwiftUI

enum SwitchDirection: String, CaseIterable, Identifiable {
    case compress = "NSP/XCI → NSZ/XCZ"
    case decompress = "NSZ/XCZ → NSP/XCI"
    case verify = "Verify"

    var id: String { rawValue }

    var acceptedExtensions: [String] {
        switch self {
        case .compress: return ["nsp", "xci"]
        case .decompress: return ["nsz", "xcz", "ncz"]
        case .verify: return ["nsp", "nsz", "xci", "xcz"]
        }
    }

    var actionTitle: String {
        switch self {
        case .compress: return "Compress"
        case .decompress: return "Decompress"
        case .verify: return "Verify"
        }
    }

    var explanation: String {
        switch self {
        case .compress:
            return "Compresses the NCA files inside a dump with zStandard. "
                 + "The result installs on a modded Switch exactly like the original."
        case .decompress:
            return "Restores the original NSP or XCI byte-for-byte. "
                 + "A loose NCZ is turned back into an NCA."
        case .verify:
            return "Re-hashes an existing dump and reports mismatches. Nothing is written."
        }
    }
}

struct SwitchConvertView: View {
    @ObservedObject var detector: ToolDetector

    @AppStorage("nszKeysPath") private var storedKeysPath: String = ""

    @State private var direction: SwitchDirection = .compress
    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var options = NszOptions()
    @State private var quickVerify = true
    @State private var autoDetectedKeys: URL? = nil
    @State private var isRunning = false
    @StateObject private var logBuffer = LogBuffer()
    @StateObject private var relay = NszProgressRelay()
    @State private var currentTask: Task<Void, Never>? = nil
    @State private var statusMessage = ""

    private var tool: NszTool? {
        guard let executable = detector.tool(id: "nsz")?.executableURL else { return nil }
        return NszTool(executableURL: executable, keysURL: keysURL)
    }

    /// The keys file handed to nsz: the one the user picked, otherwise whichever
    /// nsz would have found on its own.
    private var keysURL: URL? {
        if !storedKeysPath.isEmpty { return URL(fileURLWithPath: storedKeysPath) }
        return autoDetectedKeys
    }

    private var isAppleSilicon: Bool { NszTool.isAppleSilicon }

    private var canRun: Bool {
        !inputFiles.isEmpty && tool != nil && keysURL != nil && isAppleSilicon && !isRunning
    }

    var body: some View {
        page
            .navigationTitle("Switch NSZ")
            .navigationSubtitle("NSP ↔ NSZ · XCI ↔ XCZ (Apple Silicon only)")
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !isAppleSilicon { intelBanner }
                    if tool == nil, let managed = detector.tool(id: "nsz") {
                        // No point offering an arm64 download to an Intel Mac.
                        MissingToolBanner(
                            tool: managed,
                            onInstall: isAppleSilicon ? { detector.install(toolID: "nsz") } : nil
                        )
                    }
                    if keysURL == nil { keysBanner }

                    Picker("Direction", selection: $direction) {
                        ForEach(SwitchDirection.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: direction) { _, _ in inputFiles = [] }

                    DropZoneView(
                        acceptedExtensions: direction.acceptedExtensions,
                        droppedURLs: $inputFiles
                    )

                    optionsBox
                    keysRow
                    if direction != .verify { outputDirRow }

                    if !logBuffer.lines.isEmpty { ConversionLogView(lines: logBuffer.lines) }
                    if isRunning {
                        ProgressView(value: relay.fraction).progressViewStyle(.linear)
                        Text(relay.step.isEmpty ? statusMessage : relay.step)
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }

                    HStack {
                        Spacer()
                        Button("Clear") { inputFiles = []; logBuffer.clear(); statusMessage = "" }
                            .disabled(isRunning)
                        if isRunning {
                            Button("Cancel") { currentTask?.cancel() }
                        }
                        Button(direction.actionTitle) { convert() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!canRun)
                    }
                }
                .padding()
            }
        }
        .onAppear { autoDetectedKeys = NszTool.discoveredKeysFile() }
    }

    // MARK: - Header


    // MARK: - Banners

    // nsz publishes an arm64 macOS build and nothing else. Rosetta translates
    // Intel to ARM and not the reverse, so on an Intel Mac there is no fallback.
    private var intelBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Apple Silicon required").fontWeight(.semibold)
                Text("nsz only publishes an arm64 macOS build, and Rosetta cannot run ARM code on an Intel Mac. "
                   + "This converter is unavailable on this machine.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private var keysBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "key.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Keys file required").fontWeight(.semibold)
                Text("nsz cannot read a Switch dump without a prod.keys file, and it needs one even to decompress. "
                   + "MacMan cannot supply keys — dump them from your own console and select the file below.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Options

    private var optionsBox: some View {
        GroupBox("Options") {
            VStack(alignment: .leading, spacing: 12) {
                Text(direction.explanation)
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                switch direction {
                case .compress:
                    compressOptions
                case .decompress:
                    Toggle("Overwrite existing files", isOn: $options.overwrite)
                case .verify:
                    Toggle("Quick verify (NCA hashes only)", isOn: $quickVerify)
                    Text(quickVerify
                         ? "Skips the container hash. Much faster on large dumps."
                         : "Hashes the whole container as well as every NCA inside it.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var compressOptions: some View {
        HStack {
            Text("Level:").frame(width: 100, alignment: .trailing)
            Slider(value: Binding(
                get: { Double(options.level) },
                set: { options.level = Int($0) }
            ), in: Double(NszOptions.levelRange.lowerBound)...Double(NszOptions.levelRange.upperBound), step: 1)
            Text("\(options.level)").frame(width: 24)
        }
        Text("Higher levels compress smaller and slower. 18 is the nsz default; 20 and above need a lot of memory.")
            .font(.caption).foregroundStyle(.tertiary)

        HStack {
            Text("Mode:").frame(width: 100, alignment: .trailing)
            Picker("", selection: $options.mode) {
                ForEach(NszCompressionMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
        }
        Text(options.mode.explanation)
            .font(.caption).foregroundStyle(.tertiary)

        if options.mode == .block {
            HStack {
                Text("Block size:").frame(width: 100, alignment: .trailing)
                Slider(value: Binding(
                    get: { Double(options.blockSizeExponent) },
                    set: { options.blockSizeExponent = Int($0) }
                ), in: Double(NszOptions.blockSizeRange.lowerBound)...Double(NszOptions.blockSizeRange.upperBound), step: 1)
                Text(NszOptions.blockSizeLabel(exponent: options.blockSizeExponent))
                    .frame(width: 70, alignment: .trailing)
                    .font(.callout.monospacedDigit())
            }
        }

        HStack {
            Text("Verify:").frame(width: 100, alignment: .trailing)
            Picker("", selection: $options.verification) {
                ForEach(NszVerification.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
        }
        Text(options.verification.explanation)
            .font(.caption).foregroundStyle(.tertiary)

        HStack {
            Text("Threads:").frame(width: 100, alignment: .trailing)
            Stepper(value: $options.threads, in: 0...32) {
                Text(options.threads == 0 ? "Automatic" : "\(options.threads)")
            }
            Spacer()
        }

        Toggle("Long distance mode (smaller, uses more memory)", isOn: $options.longDistance)
        Toggle("Overwrite existing files", isOn: $options.overwrite)
    }

    // MARK: - Keys row

    private var keysRow: some View {
        HStack {
            Text("Keys:").font(.callout).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(keysURL?.lastPathComponent ?? "None selected")
                    .font(.callout)
                    .foregroundStyle(keysURL == nil ? .tertiary : .primary)
                if let keysURL {
                    Text(storedKeysPath.isEmpty
                         ? "Found automatically in \(keysURL.deletingLastPathComponent().path)"
                         : keysURL.deletingLastPathComponent().path)
                        .font(.caption).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.head)
                }
            }
            Spacer()
            Button("Choose…") { chooseKeysFile() }
            if !storedKeysPath.isEmpty {
                Button("Reset") {
                    storedKeysPath = ""
                    autoDetectedKeys = NszTool.discoveredKeysFile()
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func chooseKeysFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Keys File"
        panel.message = "Choose your prod.keys or keys.txt file"
        // The usual home for these files is ~/.switch, which Finder hides.
        panel.showsHiddenFiles = true
        let defaultDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".switch")
        if FileManager.default.fileExists(atPath: defaultDir.path) {
            panel.directoryURL = defaultDir
        }
        if panel.runModal() == .OK, let url = panel.url {
            storedKeysPath = url.path
        }
    }

    // MARK: - Output row

    private var outputDirRow: some View {
        HStack {
            Text("Output:").font(.callout).foregroundStyle(.secondary)
            Text(outputDir?.lastPathComponent ?? "Same as source")
                .font(.callout).foregroundStyle(outputDir == nil ? .tertiary : .primary)
            Spacer()
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true; panel.canChooseFiles = false
                panel.prompt = "Select Output Folder"
                if panel.runModal() == .OK { outputDir = panel.url }
            }
            if outputDir != nil { Button("Reset") { outputDir = nil } }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Run

    private func convert() {
        guard let tool else { return }
        isRunning = true
        logBuffer.clear()
        relay.reset()

        let direction = direction
        let options = options
        let quickVerify = quickVerify
        let outputDir = outputDir
        let files = inputFiles

        currentTask = Task {
            let log = logBuffer
            let relay = relay
            let total = Double(files.count)

            for (index, url) in files.enumerated() {
                if Task.isCancelled { break }
                await MainActor.run { statusMessage = "Processing \(url.lastPathComponent)…" }

                // nsz reports progress per file; scale it into the batch.
                let name = url.lastPathComponent
                let onProgress: @Sendable (Double?, String) -> Void = { fraction, step in
                    relay.report(
                        fraction: (Double(index) + (fraction ?? 0)) / total,
                        step: "\(name) — \(step)"
                    )
                }

                do {
                    switch direction {
                    case .compress, .decompress:
                        // nsz names its own output; it writes into the temp folder and
                        // SafeOutput moves the finished file to where nsz would have put it.
                        guard let expected = NszTool.outputURL(for: url, outputDir: outputDir) else {
                            throw NszToolError.unsupportedInput(url)
                        }
                        let compress = direction == .compress
                        let outcome = try await SafeOutput.write(to: expected, inputBytes: GameDetector.fileSize(url)) { temp in
                            let dir = temp.deletingLastPathComponent()
                            if compress {
                                try await tool.compress(input: url, outputDir: dir, options: options,
                                                        onLog: { log.append($0) }, onProgress: onProgress)
                            } else {
                                try await tool.decompress(input: url, outputDir: dir, overwrite: true,
                                                          onLog: { log.append($0) }, onProgress: onProgress)
                            }
                        }
                        logBuffer.append(SafeOutput.logLine(outcome))
                    case .verify:
                        try await tool.verify(
                            input: url, quick: quickVerify,
                            onLog: { log.append($0) }, onProgress: onProgress
                        )
                        logBuffer.append("✓ \(url.lastPathComponent) verified")
                    }
                } catch {
                    if Task.isCancelled { break }
                    logBuffer.append("✗ \(url.lastPathComponent): \(error.localizedDescription)")
                }

                relay.report(fraction: Double(index + 1) / total, step: "")
            }

            await MainActor.run {
                isRunning = false
                statusMessage = Task.isCancelled ? "Cancelled" : "Done"
                currentTask = nil
            }
        }
    }
}

/// Bridges nsz's background progress callbacks onto the main actor.
///
/// Progress arrives on the pipe queue, which cannot touch SwiftUI state
/// directly. This mirrors `LogBuffer`: record the latest value under a lock from
/// any thread, then publish it in one coalesced hop to the main actor, so a
/// chatty tool cannot flood the UI with a hop per line.
@MainActor
final class NszProgressRelay: ObservableObject {
    @Published private(set) var fraction: Double = 0
    @Published private(set) var step: String = ""

    private let lock = NSLock()
    private nonisolated(unsafe) var pendingFraction: Double = 0
    private nonisolated(unsafe) var pendingStep: String = ""
    private nonisolated(unsafe) var flushScheduled = false

    /// Safe to call from any thread.
    nonisolated func report(fraction: Double, step: String) {
        let shouldSchedule: Bool = lock.withLock {
            pendingFraction = fraction
            pendingStep = step
            if flushScheduled { return false }
            flushScheduled = true
            return true
        }
        if shouldSchedule {
            Task { @MainActor in self.flush() }
        }
    }

    func reset() {
        lock.withLock {
            pendingFraction = 0
            pendingStep = ""
            flushScheduled = false
        }
        fraction = 0
        step = ""
    }

    private func flush() {
        let (nextFraction, nextStep): (Double, String) = lock.withLock {
            flushScheduled = false
            return (pendingFraction, pendingStep)
        }
        fraction = nextFraction
        step = nextStep
    }
}
