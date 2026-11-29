import SwiftUI

struct EcmConvertView: View {
    @ObservedObject var detector: ToolDetector

    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var decompress = true
    @State private var isRunning = false
    @StateObject private var logBuffer = LogBuffer()
    @State private var currentTask: Task<Void, Never>? = nil
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    private var tool: EcmTool? {
        detector.tool(id: "ecm").flatMap { $0.executableURL.flatMap { EcmTool.from(ecmURL: $0) } }
    }

    var body: some View {
        page
            .navigationTitle("ECM")
            .navigationSubtitle("PS1 BIN images, using ecm and unecm")
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tool == nil, let managed = detector.tool(id: "ecm") {
                        MissingToolBanner(tool: managed, onInstall: { detector.install(toolID: "ecm") })
                    }

                    DropZoneView(
                        acceptedExtensions: decompress ? ["ecm"] : ["bin", "img", "iso"],
                        droppedURLs: $inputFiles
                    )

                    GroupBox("Options") {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle("Decompress (.ecm → .bin)", isOn: $decompress)
                                .onChange(of: decompress) { _, _ in inputFiles = [] }
                            Text(decompress
                                 ? "Restores the original BIN file from an ECM archive."
                                 : "Strips error-correction data from a BIN file to produce a smaller .ecm archive.")
                                .font(.caption).foregroundStyle(.secondary)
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
                let output = EcmTool.outputURL(for: url, decompress: decompress, outputDir: outputDir)
                await MainActor.run { statusMessage = "Processing \(url.lastPathComponent)…" }
                do {
                    let decompress = decompress
                    let outcome = try await SafeOutput.write(to: output, inputBytes: GameDetector.fileSize(url)) { temp in
                        if decompress {
                            try await tool.decompress(input: url, output: temp) { log.append($0) }
                        } else {
                            try await tool.compress(input: url, output: temp) { log.append($0) }
                        }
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
