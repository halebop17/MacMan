import SwiftUI

struct CHDConvertView: View {
    @ObservedObject var detector: ToolDetector

    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var isRunning = false
    @State private var logLines: [String] = []
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    private var tool: CHDManTool? {
        detector.tool(id: "chdman").flatMap { $0.executableURL.map { CHDManTool(executableURL: $0) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tool == nil {
                        MissingToolBanner(toolName: "chdman", installNote: "brew install rom-tools")
                    }

                    DropZoneView(
                        acceptedExtensions: ["bin", "cue", "iso", "chd", "img", "gdi"],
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

                        Button("Convert to CHD") { convert() }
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
            Text("Compress PS1 · PS2 · Dreamcast · Saturn · Sega CD disc images into CHD format")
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
                let output = CHDManTool.outputURL(for: url, outputDir: outputDir)
                await MainActor.run {
                    statusMessage = "Converting \(url.lastPathComponent)…"
                }
                let op: CHDManOperation = url.pathExtension.lowercased() == "cue"
                    ? .createFromBinCue(cue: url, output: output)
                    : .createFromISO(iso: url, output: output)

                do {
                    try await tool.run(operation: op) { line in
                        Task { @MainActor in logLines.append(line) }
                    }
                    await MainActor.run { logLines.append("✓ \(output.lastPathComponent)") }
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
    let toolName: String
    let installNote: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(toolName) not found").fontWeight(.medium)
                Text(installNote)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
            Spacer()
        }
        .padding(12)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.orange.opacity(0.3)))
    }
}
