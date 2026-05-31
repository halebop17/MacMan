import SwiftUI

struct CSOConvertView: View {
    @ObservedObject var detector: ToolDetector

    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var compressionLevel: Int = 9
    @State private var decompress = false
    @State private var isRunning = false
    @StateObject private var logBuffer = LogBuffer()
    @State private var currentTask: Task<Void, Never>? = nil
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    private var tool: MaxCSOTool? {
        detector.tool(id: "maxcso").flatMap { $0.executableURL.map { MaxCSOTool(executableURL: $0) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tool == nil, let managed = detector.tool(id: "maxcso") {
                        MissingToolBanner(tool: managed, onInstall: { detector.install(toolID: "maxcso") })
                    }

                    DropZoneView(
                        acceptedExtensions: decompress ? ["cso", "zso"] : ["iso"],
                        droppedURLs: $inputFiles
                    )

                    GroupBox("Options") {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle("Decompress (CSO/ZSO → ISO)", isOn: $decompress)
                                .onChange(of: decompress) { _, _ in inputFiles = [] }
                            if !decompress {
                                HStack {
                                    Text("Level:").frame(width: 80, alignment: .trailing)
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
                        Button(decompress ? "Decompress" : "Compress") { convert() }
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
            Text("PSP CSO Converter").font(.title2).bold()
            Text("Compress PSP ISOs to CSO/ZSO format using maxcso")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding()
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
                let output = MaxCSOTool.outputURL(for: url, decompress: decompress, outputDir: outputDir)
                await MainActor.run { statusMessage = "Processing \(url.lastPathComponent)…" }
                do {
                    if decompress {
                        try await tool.decompress(input: url, output: output) { log.append($0) }
                    } else {
                        try await tool.compress(input: url, output: output, level: compressionLevel) { log.append($0) }
                    }
                    logBuffer.append("✓ \(output.lastPathComponent)")
                } catch {
                    logBuffer.append("✗ \(url.lastPathComponent): \(error.localizedDescription)")
                }
                await MainActor.run { progress = Double(i + 1) / total }
            }
            await MainActor.run { isRunning = false; statusMessage = Task.isCancelled ? "Cancelled" : "Done"; currentTask = nil }
        }
    }
}
