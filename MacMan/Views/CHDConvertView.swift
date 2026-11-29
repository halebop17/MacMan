import SwiftUI

struct CHDConvertView: View {
    @ObservedObject var detector: ToolDetector

    enum Mode: String, CaseIterable, Identifiable {
        case toCHD = "To CHD"
        case fromCHD = "From CHD"

        var id: String { rawValue }
        var title: String { rawValue }
    }

    enum ExtractionFormat: String, CaseIterable, Identifiable {
        case binCue = "Bin/Cue"
        case iso = "ISO"

        var id: String { rawValue }
        var fileExtension: String {
            switch self {
            case .binCue: return "cue"
            case .iso: return "iso"
            }
        }
    }

    // CHD distinguishes CD- and DVD-based media; an .iso can be either.
    // Automatic inspects each ISO (see CHDManTool.detectMedia); CD and DVD force it.
    enum DiscType: String, CaseIterable, Identifiable {
        case automatic = "Automatic"
        case cd = "CD"
        case dvd = "DVD"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .toCHD
    @State private var extractionFormat: ExtractionFormat = .binCue
    @State private var discType: DiscType = .automatic
    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var isRunning = false
    @StateObject private var logBuffer = LogBuffer()
    @State private var currentTask: Task<Void, Never>? = nil
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    private var tool: CHDManTool? {
        detector.tool(id: "chdman").flatMap { $0.executableURL.map { CHDManTool(executableURL: $0) } }
    }

    private var acceptedExtensions: [String] {
        switch mode {
        case .toCHD:
            return ["bin", "cue", "iso", "img", "gdi"]
        case .fromCHD:
            return ["chd"]
        }
    }

    private var buttonLabel: String {
        switch mode {
        case .toCHD: return "Convert to CHD"
        case .fromCHD: return "Extract from CHD"
        }
    }

    private func extractionOutputURL(for input: URL) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(extractionFormat.fileExtension)
    }

    private func cueOutputURL(for input: URL) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("cue")
    }

    private func binOutputURL(for input: URL) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("bin")
    }

    var body: some View {
        page
            .navigationTitle("CHD")
            .navigationSubtitle(mode == .toCHD ? "PS1 · PS2 · PSP · Dreamcast · Saturn · Sega CD" : "Extract CHD back to BIN/CUE or ISO")
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tool == nil, let managed = detector.tool(id: "chdman") {
                        MissingToolBanner(tool: managed, onInstall: { detector.install(toolID: "chdman") })
                    }

                    Picker("Mode", selection: $mode) {
                        ForEach(Mode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: mode) { _, _ in
                        inputFiles = []
                        logBuffer.clear()
                        statusMessage = ""
                    }

                    if mode == .toCHD {
                        GroupBox("Disc type (for ISO input)") {
                            VStack(alignment: .leading, spacing: 6) {
                                Picker("Disc type", selection: $discType) {
                                    ForEach(DiscType.allCases) { Text($0.rawValue).tag($0) }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                Text("Automatic picks CD or DVD for each ISO (PSP, GameCube and Wii are always DVD; PS2 by size). Override only if a PS2 game fails. Bin/Cue and GDI inputs are always CD.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    if mode == .fromCHD {
                        GroupBox("Extract format") {
                            Picker("Format", selection: $extractionFormat) {
                                ForEach(ExtractionFormat.allCases) { format in
                                    Text(format.rawValue).tag(format)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                    }

                    DropZoneView(
                        acceptedExtensions: acceptedExtensions,
                        droppedURLs: $inputFiles
                    )

                    outputDirPicker

                    if !logBuffer.lines.isEmpty {
                        ConversionLogView(lines: logBuffer.lines)
                    }

                    if isRunning {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                        Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                    }

                    HStack {
                        Spacer()
                        Button("Clear") {
                            inputFiles = []
                            logBuffer.clear()
                            statusMessage = ""
                        }
                        .disabled(isRunning)

                        if isRunning {
                            Button("Cancel") { currentTask?.cancel() }
                        }

                        Button(buttonLabel) { convert() }
                            .buttonStyle(.borderedProminent)
                            .disabled(inputFiles.isEmpty || tool == nil || isRunning)
                    }
                }
                .padding()
            }
        }
    }


    private var outputDirPicker: some View {
        HStack {
            Text("Output:")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(outputDir?.lastPathComponent ?? "Same as source")
                .font(.callout)
                .foregroundStyle(outputDir == nil ? .tertiary : .primary)
            Spacer()
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.prompt = "Select Output Folder"
                if panel.runModal() == .OK { outputDir = panel.url }
            }
            if outputDir != nil {
                Button("Reset") { outputDir = nil }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func convert() {
        guard let tool else { return }
        isRunning = true
        logBuffer.clear()
        progress = 0

        currentTask = Task {
            let log = logBuffer
            let total = Double(inputFiles.count)
            for (i, url) in inputFiles.enumerated() {
                if Task.isCancelled { break }
                await MainActor.run {
                    statusMessage = mode == .toCHD ? "Converting \(url.lastPathComponent)…" : "Extracting \(url.lastPathComponent)…"
                }
                // Each operation is built against a temp path; SafeOutput moves the
                // result (and a .cue's .bin) into place only once it's complete.
                let finalURL: URL
                let makeOp: (URL) -> CHDManOperation
                var verify: (@Sendable (URL) async throws -> Void)? = nil
                if mode == .toCHD {
                    finalURL = CHDManTool.outputURL(for: url, outputDir: outputDir)
                    // Bin/Cue and GDI are CD-only; an ISO follows the disc-type picker,
                    // and Automatic looks at the image itself.
                    let isISO = url.pathExtension.lowercased() == "iso"
                    let media: CHDManTool.DiscMedia
                    switch (isISO, discType) {
                    case (false, _): media = .cd
                    case (true, .cd): media = .cd
                    case (true, .dvd): media = .dvd
                    case (true, .automatic):
                        media = CHDManTool.detectMedia(forISO: url)
                        log.append("\(url.lastPathComponent): detected \(media == .dvd ? "DVD" : "CD") image")
                    }
                    makeOp = { temp in
                        media == .dvd ? .createDVD(input: url, output: temp) : .createCD(input: url, output: temp)
                    }
                    verify = { file in try await tool.verify(input: file) { log.append($0) } }
                } else {
                    switch extractionFormat {
                    case .binCue:
                        finalURL = cueOutputURL(for: url)
                        makeOp = { temp in
                            .extractToCue(chd: url, cueOutput: temp,
                                          binOutput: temp.deletingPathExtension().appendingPathExtension("bin"))
                        }
                    case .iso:
                        finalURL = extractionOutputURL(for: url)
                        makeOp = { temp in .extractToISO(chd: url, output: temp) }
                    }
                }

                do {
                    let outcome = try await SafeOutput.write(
                        to: finalURL, inputBytes: GameDetector.fileSize(url), verify: verify
                    ) { temp in
                        _ = try await tool.run(operation: makeOp(temp)) { log.append($0) }
                    }
                    logBuffer.append(SafeOutput.logLine(outcome))
                } catch {
                    logBuffer.append("✗ \(url.lastPathComponent): \(error.localizedDescription)")
                }
                await MainActor.run { progress = Double(i + 1) / total }
            }
            await MainActor.run {
                isRunning = false
                statusMessage = Task.isCancelled ? "Cancelled" : "Done"
                currentTask = nil
            }
        }
    }
}

struct MissingToolBanner: View {
    let tool: ManagedTool
    var onInstall: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(tool.displayName) not found").fontWeight(.medium)
                bannerDetail
            }
            Spacer()
            bannerAction
        }
        .padding(12)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.orange.opacity(0.3)))
    }

    @ViewBuilder
    private var bannerDetail: some View {
        switch tool.installMethod {
        case .brew(let formula):
            Text("brew install \(formula)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        case .buildFromSource:
            Text("Can be built and installed automatically")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .downloadApp(_, let hint):
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
        case .downloadJar(_, let jarName):
            Text("Downloads \(jarName) from GitHub (requires Java)")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .downloadZip(_, let binaryName):
            Text("Downloads \(binaryName) from GitHub (~30 MB)")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .downloadBinary(_, let binaryName):
            Text("Downloads \(binaryName) from GitHub (~10 MB)")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .bundled:
            Text("Bundled with MacMan")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .notAvailableOnMac:
            Text("No Mac build available")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var bannerAction: some View {
        switch tool.installMethod {
        case .brew:
            if let onInstall {
                Button("Install") { onInstall() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        case .buildFromSource:
            if let onInstall {
                Button("Build & Install") { onInstall() }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .controlSize(.small)
            }
        case .downloadApp(let url, _):
            Button("Open Download Page") {
                if let u = URL(string: url) { NSWorkspace.shared.open(u) }
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
            .controlSize(.small)
        case .downloadJar:
            if let onInstall {
                Button("Download JAR") { onInstall() }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .controlSize(.small)
            }
        case .downloadZip:
            if let onInstall {
                Button("Download") { onInstall() }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .controlSize(.small)
            }
        case .downloadBinary:
            if let onInstall {
                Button("Download") { onInstall() }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .controlSize(.small)
            }
        case .bundled:
            EmptyView()
        case .notAvailableOnMac:
            EmptyView()
        }
    }
}
