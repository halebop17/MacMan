import SwiftUI

struct EcmConvertView: View {
    @ObservedObject var detector: ToolDetector

    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var decompress = true
    @State private var isRunning = false
    @State private var logLines: [String] = []
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    private var tool: EcmTool? {
        detector.tool(id: "ecm").flatMap { $0.executableURL.flatMap { EcmTool.from(ecmURL: $0) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tool == nil, let managed = detector.tool(id: "ecm") {
                        MissingToolBanner(tool: managed, onInstall: { detector.install(toolID: "ecm") })
                    }

                    DropZoneView(
                        acceptedExtensions: decompress ? ["ecm"] : ["bin", "img", "iso"],
                        onDrop: { _ in },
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

                    if !logLines.isEmpty { ConversionLogView(lines: logLines) }
                    if isRunning {
                        ProgressView(value: progress).progressViewStyle(.linear)
                        Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                    }

                    HStack {
                        Spacer()
                        Button("Clear") { inputFiles = []; logLines = []; statusMessage = "" }.disabled(isRunning)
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
            Text("ECM Converter").font(.title2).bold()
            Text("Compress and decompress PS1 BIN images using ecm/unecm")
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
        isRunning = true; logLines = []; progress = 0
        Task {
            let total = Double(inputFiles.count)
            for (i, url) in inputFiles.enumerated() {
                let output = EcmTool.outputURL(for: url, decompress: decompress, outputDir: outputDir)
                await MainActor.run { statusMessage = "Processing \(url.lastPathComponent)…" }
                do {
                    if decompress {
                        try await tool.decompress(input: url, output: output) { line in
                            Task { @MainActor in logLines.append(line) }
                        }
                    } else {
                        try await tool.compress(input: url, output: output) { line in
                            Task { @MainActor in logLines.append(line) }
                        }
                    }
                    await MainActor.run { logLines.append("✓ \(output.lastPathComponent)") }
                } catch {
                    await MainActor.run { logLines.append("✗ \(url.lastPathComponent): \(error.localizedDescription)") }
                }
                await MainActor.run { progress = Double(i + 1) / total }
            }
            await MainActor.run { isRunning = false; statusMessage = "Done" }
        }
    }
}
