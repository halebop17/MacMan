import SwiftUI

struct WiiUConvertView: View {
    @ObservedObject var detector: ToolDetector

    // MARK: - Operation modes

    enum ConversionMode: String, CaseIterable, Identifiable {
        case compressToWUX     = "WUD → WUX"
        case decompressToWUD   = "WUX → WUD"
        case extractAll        = "Extract All"
        case extractContent    = "Extract Content"
        case extractTicket     = "Extract Ticket"
        case extractHashes     = "Extract Hashes"
        case decryptPartition  = "Decrypt Partition"

        var id: String { rawValue }

        var acceptedInputExtensions: [String] {
            switch self {
            case .compressToWUX:    return ["wud"]
            case .decompressToWUD:  return ["wux"]
            default:                return ["wud", "wux"]
            }
        }

        // Every remaining operation writes output; JWUDTool has no single-image
        // verify (its only verify compares two images), so that mode was removed.
        var needsOutputDir: Bool { true }

        var description: String {
            switch self {
            case .compressToWUX:    return "Losslessly compress a .wud image to .wux"
            case .decompressToWUD:  return "Decompress a .wux back to a full .wud image"
            case .extractAll:       return "Extract .app, .tmd, .tik, .cert, and .h3 files"
            case .extractContent:   return "Extract .app content files only"
            case .extractTicket:    return "Extract title ticket (.tik) only"
            case .extractHashes:    return "Extract .h3 hash files only"
            case .decryptPartition: return "Decrypt the full game partition to a folder"
            }
        }
    }

    // MARK: - State

    @State private var mode: ConversionMode = .compressToWUX
    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var commonKeyURL: URL? = nil
    @State private var gameKeyURL: URL? = nil
    @State private var isRunning = false
    @StateObject private var logBuffer = LogBuffer()
    @State private var currentTask: Task<Void, Never>? = nil
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    // MARK: - Tool resolution

    private var javaURL: URL? { WiiUTool.findJava() }
    private var jarURL: URL? { WiiUTool.jarURL() }

    private var isToolReady: Bool { javaURL != nil && jarURL != nil }

    private var tool: WiiUTool? {
        guard let java = javaURL, let jar = jarURL else { return nil }
        return WiiUTool(
            javaURL: java,
            jarURL: jar,
            commonKeyURL: commonKeyURL,
            gameKeyURL: gameKeyURL
        )
    }

    // MARK: - Body

    var body: some View {
        page
            .navigationTitle("Wii U")
            .navigationSubtitle("WUD · WUX · extract · decrypt, using JWUDTool")
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !isToolReady {
                        missingToolBanner
                    }

                    GroupBox("Conversion") {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("Mode", selection: $mode) {
                                ForEach(ConversionMode.allCases) { m in
                                    Text(m.rawValue).tag(m)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .onChange(of: mode) { _, _ in inputFiles = []; logBuffer.clear(); statusMessage = "" }

                            Text(mode.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }

                    DropZoneView(
                        acceptedExtensions: mode.acceptedInputExtensions,
                        droppedURLs: $inputFiles
                    )

                    keyFilesSection

                    if mode.needsOutputDir {
                        outputDirPicker
                    }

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
                            inputFiles = []; logBuffer.clear(); statusMessage = ""
                        }
                        .disabled(isRunning)

                        if isRunning {
                            Button("Cancel") { currentTask?.cancel() }
                        }

                        Button(actionLabel) { run() }
                            .buttonStyle(.borderedProminent)
                            .disabled(inputFiles.isEmpty || !isToolReady || isRunning)
                    }
                }
                .padding()
            }
        }
    }

    // MARK: - Header


    // MARK: - Missing tool banner

    private var missingToolBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                if javaURL == nil {
                    Text("Java not found").fontWeight(.medium)
                    Text("Install Java to use this converter")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("JWUDTool.jar not installed").fontWeight(.medium)
                    if let managed = detector.tool(id: "jwudtool") {
                        switch managed.installMethod {
                        case .brew(let f):
                            Text("brew install \(f)").font(.caption.monospaced()).foregroundStyle(.secondary)
                        default:
                            Text("Use the Tool Status page to install it")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Spacer()
            if javaURL != nil, let managed = detector.tool(id: "jwudtool") {
                Button("Install") { detector.install(toolID: managed.id) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.orange.opacity(0.3)))
    }

    // MARK: - Key files section

    private var keyFilesSection: some View {
        GroupBox("Keys (optional)") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Most operations require common.key and game.key files.")
                    .font(.caption).foregroundStyle(.secondary)

                keyFilePicker(label: "common.key", url: $commonKeyURL)
                keyFilePicker(label: "game.key", url: $gameKeyURL)
            }
            .padding(.vertical, 4)
        }
    }

    private func keyFilePicker(label: String, url: Binding<URL?>) -> some View {
        HStack {
            Text(label)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .trailing)
            Text(url.wrappedValue?.lastPathComponent ?? "Not selected")
                .font(.callout)
                .foregroundStyle(url.wrappedValue == nil ? .tertiary : .primary)
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            if url.wrappedValue != nil {
                Button("Clear") { url.wrappedValue = nil }
                    .controlSize(.small)
            }
            Button("Browse…") {
                let panel = NSOpenPanel()
                panel.allowsMultipleSelection = false
                panel.canChooseDirectories = false
                if panel.runModal() == .OK { url.wrappedValue = panel.url }
            }
            .controlSize(.small)
        }
    }

    // MARK: - Output dir picker

    private var outputDirPicker: some View {
        HStack {
            Text("Output:")
                .font(.callout).foregroundStyle(.secondary)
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
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Action label

    private var actionLabel: String {
        switch mode {
        case .compressToWUX:    return "Compress to WUX"
        case .decompressToWUD:  return "Decompress to WUD"
        default:                return "Extract"
        }
    }

    // MARK: - Run

    private func run() {
        guard let tool else { return }
        isRunning = true; logBuffer.clear(); progress = 0

        currentTask = Task {
            let log = logBuffer
            let total = Double(inputFiles.count)
            for (i, url) in inputFiles.enumerated() {
                if Task.isCancelled { break }
                await MainActor.run { statusMessage = "Processing \(url.lastPathComponent)…" }

                let op: WiiUOperation
                switch mode {
                case .compressToWUX:
                    let out = WiiUTool.compressedURL(for: url, outputDir: outputDir)
                    op = .compress(input: url, output: out)
                case .decompressToWUD:
                    let out = WiiUTool.decompressedURL(for: url, outputDir: outputDir)
                    op = .decompress(input: url, output: out)
                case .extractAll:
                    let out = WiiUTool.extractionDir(for: url, outputDir: outputDir)
                    op = .extractAll(input: url, output: out)
                case .extractContent:
                    let out = WiiUTool.extractionDir(for: url, outputDir: outputDir)
                    op = .extractContent(input: url, output: out)
                case .extractTicket:
                    let out = WiiUTool.extractionDir(for: url, outputDir: outputDir)
                    op = .extractTicket(input: url, output: out)
                case .extractHashes:
                    let out = WiiUTool.extractionDir(for: url, outputDir: outputDir)
                    op = .extractHashes(input: url, output: out)
                case .decryptPartition:
                    let out = WiiUTool.extractionDir(for: url, outputDir: outputDir)
                    op = .decryptPartition(input: url, output: out)
                }

                // Compress and decompress produce one file, so they get the safe path.
                // Extract and decrypt write whole folders and keep their old behaviour.
                if mode == .compressToWUX || mode == .decompressToWUD {
                    let compress = mode == .compressToWUX
                    let final = compress ? WiiUTool.compressedURL(for: url, outputDir: outputDir)
                                         : WiiUTool.decompressedURL(for: url, outputDir: outputDir)
                    do {
                        let outcome = try await SafeOutput.write(to: final, inputBytes: GameDetector.fileSize(url)) { temp in
                            let tempOp: WiiUOperation = compress ? .compress(input: url, output: temp)
                                                                 : .decompress(input: url, output: temp)
                            try await tool.run(operation: tempOp) { log.append($0) }
                        }
                        logBuffer.append(SafeOutput.logLine(outcome))
                    } catch {
                        logBuffer.append("✗ \(url.lastPathComponent): \(error.localizedDescription)")
                    }
                    await MainActor.run { progress = Double(i + 1) / total }
                    continue
                }

                do {
                    try await tool.run(operation: op) { log.append($0) }
                    let successLabel: String
                    switch mode {
                    case .compressToWUX:   successLabel = WiiUTool.compressedURL(for: url, outputDir: outputDir).lastPathComponent
                    case .decompressToWUD: successLabel = WiiUTool.decompressedURL(for: url, outputDir: outputDir).lastPathComponent
                    default:               successLabel = WiiUTool.extractionDir(for: url, outputDir: outputDir).lastPathComponent + "/"
                    }
                    logBuffer.append("✓ \(successLabel)")
                } catch {
                    logBuffer.append("✗ \(url.lastPathComponent): \(error.localizedDescription)")
                }
                await MainActor.run { progress = Double(i + 1) / total }
            }
            await MainActor.run { isRunning = false; statusMessage = Task.isCancelled ? "Cancelled" : "Done"; currentTask = nil }
        }
    }
}
