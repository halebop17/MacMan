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

    @State private var mode: Mode = .toCHD
    @State private var extractionFormat: ExtractionFormat = .binCue
    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var isRunning = false
    @State private var logLines: [String] = []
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
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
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
                        logLines = []
                        statusMessage = ""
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
                        onDrop: { _ in },
                        droppedURLs: $inputFiles
                    )

                    outputDirPicker

                    if !logLines.isEmpty {
                        ConversionLogView(lines: logLines)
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
                            logLines = []
                            statusMessage = ""
                        }
                        .disabled(isRunning)

                        Button(buttonLabel) { convert() }
                            .buttonStyle(.borderedProminent)
                            .disabled(inputFiles.isEmpty || tool == nil || isRunning)
                    }
                }
                .padding()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("CHD Converter")
                .font(.title2).bold()
            Text(mode == .toCHD
                ? "Compress PS1 · PS2 · Dreamcast · Saturn · Sega CD disc images into CHD format"
                : "Extract CHD archives back to Bin/Cue or ISO disc images")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding()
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
        logLines = []
        progress = 0

        Task {
            let total = Double(inputFiles.count)
            for (i, url) in inputFiles.enumerated() {
                await MainActor.run {
                    statusMessage = mode == .toCHD ? "Converting \(url.lastPathComponent)…" : "Extracting \(url.lastPathComponent)…"
                }
                let op: CHDManOperation
                if mode == .toCHD {
                    let output = CHDManTool.outputURL(for: url, outputDir: outputDir)
                    op = url.pathExtension.lowercased() == "cue"
                        ? .createFromBinCue(cue: url, output: output)
                        : .createFromISO(iso: url, output: output)
                } else {
                    switch extractionFormat {
                    case .binCue:
                        let cueOutput = cueOutputURL(for: url)
                        let binOutput = binOutputURL(for: url)
                        op = .extractToCue(chd: url, cueOutput: cueOutput, binOutput: binOutput)
                    case .iso:
                        let output = extractionOutputURL(for: url)
                        op = .extractToISO(chd: url, output: output)
                    }
                }

                do {
                    _ = try await tool.run(operation: op) { line in
                        Task { @MainActor in logLines.append(line) }
                    }
                    let successName: String
                    if mode == .toCHD {
                        successName = CHDManTool.outputURL(for: url, outputDir: outputDir).lastPathComponent
                    } else {
                        successName = extractionFormat == .binCue ? cueOutputURL(for: url).lastPathComponent : extractionOutputURL(for: url).lastPathComponent
                    }
                    await MainActor.run { logLines.append("✓ \(successName)") }
                } catch {
                    await MainActor.run { logLines.append("✗ \(url.lastPathComponent): \(error.localizedDescription)") }
                }
                await MainActor.run { progress = Double(i + 1) / total }
            }
            await MainActor.run {
                isRunning = false
                statusMessage = "Done"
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
        case .notAvailableOnMac:
            EmptyView()
        }
    }
}
