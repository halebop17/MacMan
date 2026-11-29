import SwiftUI

struct RVZConvertView: View {
    @ObservedObject var detector: ToolDetector

    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var format: RVZFormat = .rvz
    @State private var compression: CompressionType = .zstd
    @State private var compressionLevel: Int = 5
    @State private var isRunning = false
    @StateObject private var logBuffer = LogBuffer()
    @State private var currentTask: Task<Void, Never>? = nil
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    private var tool: DolphinTool? {
        detector.tool(id: "dolphin-tool").flatMap { $0.executableURL.map { DolphinTool(executableURL: $0) } }
    }

    var body: some View {
        page
            .navigationTitle("RVZ / GCZ")
            .navigationSubtitle("GameCube and Wii, using Dolphin's tool")
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tool == nil, let managed = detector.tool(id: "dolphin-tool") {
                        MissingToolBanner(tool: managed)
                    }

                    DropZoneView(
                        acceptedExtensions: ["iso", "gcm", "gcz", "rvz", "wia", "wbfs"],
                        droppedURLs: $inputFiles
                    )

                    formatOptions
                    outputDirPicker

                    if !logBuffer.lines.isEmpty { ConversionLogView(lines: logBuffer.lines) }
                    if isRunning {
                        ProgressView(value: progress).progressViewStyle(.linear)
                        Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                    }

                    HStack {
                        Spacer()
                        Button("Clear") { inputFiles = []; logBuffer.clear(); statusMessage = "" }
                            .disabled(isRunning)
                        if isRunning {
                            Button("Cancel") { currentTask?.cancel() }
                        }
                        Button("Convert") { convert() }
                            .buttonStyle(.borderedProminent)
                            .disabled(inputFiles.isEmpty || tool == nil || isRunning)
                    }
                }
                .padding()
            }
        }
    }


    private var formatOptions: some View {
        GroupBox("Options") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Format:").frame(width: 100, alignment: .trailing)
                    Picker("", selection: $format) {
                        ForEach(RVZFormat.allCases) { f in Text(f.displayName).tag(f) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                if format == .rvz {
                    HStack {
                        Text("Compression:").frame(width: 100, alignment: .trailing)
                        Picker("", selection: $compression) {
                            ForEach(CompressionType.allCases) { c in Text(c.rawValue).tag(c) }
                        }
                        .pickerStyle(.menu).labelsHidden().frame(width: 120)
                    }
                    HStack {
                        Text("Level:").frame(width: 100, alignment: .trailing)
                        Slider(value: Binding(
                            get: { Double(compressionLevel) },
                            set: { compressionLevel = Int($0) }
                        ), in: 1...9, step: 1)
                        Text("\(compressionLevel)").frame(width: 20)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var outputDirPicker: some View {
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

    private func convert() {
        guard let tool else { return }
        isRunning = true; logBuffer.clear(); progress = 0
        currentTask = Task {
            let log = logBuffer
            let total = Double(inputFiles.count)
            for (i, url) in inputFiles.enumerated() {
                if Task.isCancelled { break }
                let output = DolphinTool.outputURL(for: url, format: format, outputDir: outputDir)
                await MainActor.run { statusMessage = "Converting \(url.lastPathComponent)…" }
                do {
                    let (format, compression, level) = (format, compression, compressionLevel)
                    var verify: (@Sendable (URL) async throws -> Void)? = nil
                    if !(format == .iso) {
                        verify = { file in try await tool.verify(input: file) { log.append($0) } }
                    }
                    let outcome = try await SafeOutput.write(
                        to: output, inputBytes: GameDetector.fileSize(url),
                        verify: verify
                    ) { temp in
                        try await tool.convert(input: url, output: temp, format: format, compression: compression,
                                               compressionLevel: level) { log.append($0) }
                    }
                    logBuffer.append(SafeOutput.logLine(outcome))
                } catch {
                    logBuffer.append("✗ \(url.lastPathComponent): \(error.localizedDescription)")
                }
                await MainActor.run { progress = Double(i + 1) / total }
            }
            await MainActor.run { isRunning = false; statusMessage = Task.isCancelled ? "Cancelled" : "Done"; currentTask = nil }
        }
    }
}
