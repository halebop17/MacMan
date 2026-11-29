import SwiftUI

struct WBFSConvertView: View {
    @ObservedObject var detector: ToolDetector

    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var targetFormat: WitFormat = .wbfs
    @State private var splitForFAT32 = false
    @State private var isRunning = false
    @StateObject private var logBuffer = LogBuffer()
    @State private var currentTask: Task<Void, Never>? = nil
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    private var tool: WitTool? {
        detector.tool(id: "wit").flatMap { $0.executableURL.map { WitTool(executableURL: $0) } }
    }

    var body: some View {
        page
            .navigationTitle("WBFS")
            .navigationSubtitle("GameCube and Wii for USB loaders, with FAT32 splitting")
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tool == nil, let managed = detector.tool(id: "wit") {
                        MissingToolBanner(tool: managed, onInstall: { detector.install(toolID: "wit") })
                    }

                    DropZoneView(
                        acceptedExtensions: ["iso", "wbfs", "ciso", "wdf"],
                        droppedURLs: $inputFiles
                    )

                    GroupBox("Options") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Target format:").frame(width: 120, alignment: .trailing)
                                Picker("", selection: $targetFormat) {
                                    ForEach(WitFormat.allCases) { f in
                                        Text(f.displayName).tag(f)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                            Toggle("Split for FAT32 (4 GiB chunks)", isOn: $splitForFAT32)
                                .help("Required for SD cards or USB drives formatted as FAT32. Wii loaders read split files transparently.")
                        }
                        .padding(.vertical, 4)
                    }

                    outputDirRow

                    if !logBuffer.lines.isEmpty { ConversionLogView(lines: logBuffer.lines) }
                    if isRunning {
                        ProgressView(value: progress).progressViewStyle(.linear)
                        Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                    }

                    HStack {
                        Spacer()
                        Button("Clear") { inputFiles = []; logBuffer.clear(); statusMessage = "" }.disabled(isRunning)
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


    private var outputDirRow: some View {
        HStack {
            Text("Output:").font(.callout).foregroundStyle(.secondary)
            Text(outputDir?.lastPathComponent ?? "Same as source")
                .font(.callout).foregroundStyle(outputDir == nil ? .tertiary : .primary)
            Spacer()
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true; panel.canChooseFiles = false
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
                let output = WitTool.outputURL(for: url, format: targetFormat, outputDir: outputDir)
                await MainActor.run { statusMessage = "Processing \(url.lastPathComponent)…" }
                do {
                    let (format, split) = (targetFormat, splitForFAT32)
                    let outcome = try await SafeOutput.write(to: output, inputBytes: GameDetector.fileSize(url)) { temp in
                        try await tool.convert(input: url, output: temp, format: format, split: split) { log.append($0) }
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
