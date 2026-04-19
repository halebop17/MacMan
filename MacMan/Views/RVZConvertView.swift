import SwiftUI

struct RVZConvertView: View {
    @ObservedObject var detector: ToolDetector

    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var format: RVZFormat = .rvz
    @State private var compression: CompressionType = .zstd
    @State private var compressionLevel: Int = 5
    @State private var isRunning = false
    @State private var logLines: [String] = []
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    private var tool: DolphinTool? {
        detector.tool(id: "dolphin-tool").flatMap { $0.executableURL.map { DolphinTool(executableURL: $0) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tool == nil {
                        MissingToolBanner(toolName: "DolphinTool", installNote: "Install Dolphin.app from dolphin-emu.org")
                    }

                    DropZoneView(
                        acceptedExtensions: ["iso", "gcm", "gcz", "rvz", "wia", "wbfs"],
                        onDrop: { _ in },
                        droppedURLs: $inputFiles
                    )

                    formatOptions
                    outputDirPicker

                    if !logLines.isEmpty { ConversionLogView(lines: logLines) }
                    if isRunning {
                        ProgressView(value: progress).progressViewStyle(.linear)
                        Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                    }

                    HStack {
                        Spacer()
                        Button("Clear") { inputFiles = []; logLines = []; statusMessage = "" }
                            .disabled(isRunning)
                        Button("Convert") { convert() }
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
            Text("GameCube / Wii Converter")
                .font(.title2).bold()
            Text("Convert ISO/GCM images to RVZ, GCZ, or WIA using DolphinTool")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding()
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
        isRunning = true; logLines = []; progress = 0
        Task {
            let total = Double(inputFiles.count)
            for (i, url) in inputFiles.enumerated() {
                let output = DolphinTool.outputURL(for: url, format: format, outputDir: outputDir)
                await MainActor.run { statusMessage = "Converting \(url.lastPathComponent)…" }
                do {
                    try await tool.convert(input: url, output: output, format: format, compression: compression, compressionLevel: compressionLevel) { line in
                        Task { @MainActor in logLines.append(line) }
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
