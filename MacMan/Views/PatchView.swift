import SwiftUI
import UniformTypeIdentifiers

struct PatchView: View {
    @ObservedObject var detector: ToolDetector

    @State private var romURL: URL? = nil
    @State private var patchURL: URL? = nil
    @State private var outputURL: URL? = nil
    @State private var isRunning = false
    @StateObject private var logBuffer = LogBuffer()
    @State private var currentTask: Task<Void, Never>? = nil
    @State private var statusMessage = ""

    private var xdeltaTool: XDeltaTool? {
        detector.tool(id: "xdelta3").flatMap { $0.executableURL.map { XDeltaTool(executableURL: $0) } }
    }

    private var flipsTool: FlipsTool? {
        detector.tool(id: "flips").flatMap { $0.executableURL.map { FlipsTool(executableURL: $0) } }
    }

    private var detectedFormat: PatchFormat? {
        guard let ext = patchURL?.pathExtension.lowercased() else { return nil }
        return PatchFormat.allCases.first { $0.fileExtensions.contains(ext) }
    }

    private var requiredTool: ManagedTool? {
        guard let fmt = detectedFormat else { return nil }
        return detector.tool(id: fmt.requiredToolID)
    }

    private var canApply: Bool {
        guard let fmt = detectedFormat else { return false }
        switch fmt {
        case .xdelta: return xdeltaTool != nil
        case .ips, .bps: return flipsTool != nil
        }
    }

    var body: some View {
        page
            .navigationTitle("Patch")
            .navigationSubtitle("Apply IPS, BPS or XDelta patches")
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let required = requiredTool, !required.isAvailable {
                        MissingToolBanner(tool: required, onInstall: { detector.install(toolID: required.id) })
                    }

                    filePicker(label: "ROM File", url: $romURL, extensions: ["bin", "iso", "sfc", "smc", "gba", "nds", "z64", "n64"])
                    filePicker(label: "Patch File", url: $patchURL, extensions: ["xdelta", "xdelta3", "patch", "ips", "bps"])

                    if let fmt = detectedFormat {
                        HStack {
                            Image(systemName: "info.circle")
                            Text("Detected format: \(fmt.displayName)")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    outputPicker

                    if !logBuffer.lines.isEmpty { ConversionLogView(lines: logBuffer.lines) }
                    if isRunning {
                        ProgressView().progressViewStyle(.circular)
                        Text(statusMessage).font(.caption)
                    }

                    HStack {
                        Spacer()
                        if isRunning {
                            Button("Cancel") { currentTask?.cancel() }
                        }
                        Button("Apply Patch") { applyPatch() }
                            .buttonStyle(.borderedProminent)
                            .disabled(romURL == nil || patchURL == nil || !canApply || isRunning)
                    }
                }
                .padding()
            }
        }
    }


    private func filePicker(label: String, url: Binding<URL?>, extensions: [String]) -> some View {
        HStack {
            Text("\(label):").font(.callout).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
            Text(url.wrappedValue?.lastPathComponent ?? "None selected")
                .font(.callout)
                .foregroundStyle(url.wrappedValue == nil ? .tertiary : .primary)
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Browse…") {
                let panel = NSOpenPanel()
                panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
                let utTypes = extensions.compactMap { UTType(filenameExtension: $0) }
                if !utTypes.isEmpty { panel.allowedContentTypes = utTypes }
                if panel.runModal() == .OK { url.wrappedValue = panel.url }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private var outputPicker: some View {
        HStack {
            Text("Output:").font(.callout).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
            Text(outputURL?.lastPathComponent ?? "Choose output file…")
                .font(.callout).foregroundStyle(outputURL == nil ? .tertiary : .primary)
            Spacer()
            Button("Browse…") {
                let panel = NSSavePanel()
                panel.prompt = "Save Patched ROM"
                if panel.runModal() == .OK { outputURL = panel.url }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func applyPatch() {
        guard let rom = romURL, let patch = patchURL, let fmt = detectedFormat else { return }
        let out = outputURL ?? rom.deletingLastPathComponent()
            .appendingPathComponent(rom.deletingPathExtension().lastPathComponent + "_patched")
            .appendingPathExtension(rom.pathExtension)
        isRunning = true; logBuffer.clear()

        currentTask = Task {
            let log = logBuffer
            do {
                let (xdelta, flips) = (xdeltaTool, flipsTool)
                let outcome = try await SafeOutput.write(to: out, inputBytes: GameDetector.fileSize(rom)) { temp in
                    switch fmt {
                    case .xdelta:
                        guard let tool = xdelta else { return }
                        try await tool.apply(patch: patch, source: rom, output: temp) { log.append($0) }
                    case .ips, .bps:
                        guard let tool = flips else { return }
                        try await tool.apply(patch: patch, source: rom, output: temp) { log.append($0) }
                    }
                }
                logBuffer.append(SafeOutput.logLine(outcome))
                await MainActor.run { statusMessage = "Done" }
            } catch {
                logBuffer.append("✗ \(error.localizedDescription)")
            }
            await MainActor.run { isRunning = false; currentTask = nil }
        }
    }
}
