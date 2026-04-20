import SwiftUI

struct PatchView: View {
    @ObservedObject var detector: ToolDetector

    @State private var romURL: URL? = nil
    @State private var patchURL: URL? = nil
    @State private var outputURL: URL? = nil
    @State private var isRunning = false
    @State private var logLines: [String] = []
    @State private var statusMessage = ""

    private var xdeltaTool: XDeltaTool? {
        detector.tool(id: "xdelta3").flatMap { $0.executableURL.map { XDeltaTool(executableURL: $0) } }
    }

    private var detectedFormat: PatchFormat? {
        guard let ext = patchURL?.pathExtension.lowercased() else { return nil }
        return PatchFormat.allCases.first { $0.fileExtensions.contains(ext) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if xdeltaTool == nil, let managed = detector.tool(id: "xdelta3") {
                        MissingToolBanner(tool: managed, onInstall: { detector.install(toolID: "xdelta3") })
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

                    if detectedFormat == .ips || detectedFormat == .bps {
                        HStack {
                            Image(systemName: "exclamationmark.triangle")
                            Text("IPS/BPS patching requires the Flips tool — not yet integrated. Use MultiPatch.app for now.")
                        }
                        .font(.caption).foregroundStyle(.orange)
                        .padding(10)
                        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }

                    outputPicker

                    if !logLines.isEmpty { ConversionLogView(lines: logLines) }
                    if isRunning { ProgressView().progressViewStyle(.circular); Text(statusMessage).font(.caption) }

                    HStack {
                        Spacer()
                        Button("Apply Patch") { applyPatch() }
                            .buttonStyle(.borderedProminent)
                            .disabled(romURL == nil || patchURL == nil || detectedFormat != .xdelta || xdeltaTool == nil || isRunning)
                    }
                }
                .padding()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ROM Patcher").font(.title2).bold()
            Text("Apply XDelta patches to ROMs (IPS/BPS support coming soon)")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding()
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
        guard let xdeltaTool, let rom = romURL, let patch = patchURL else { return }
        let out = outputURL ?? rom.deletingLastPathComponent()
            .appendingPathComponent(rom.deletingPathExtension().lastPathComponent + "_patched")
            .appendingPathExtension(rom.pathExtension)
        isRunning = true; logLines = []
        Task {
            do {
                try await xdeltaTool.apply(patch: patch, source: rom, output: out) { line in
                    Task { @MainActor in logLines.append(line) }
                }
                await MainActor.run { logLines.append("✓ Patch applied → \(out.lastPathComponent)"); statusMessage = "Done" }
            } catch {
                await MainActor.run { logLines.append("✗ \(error.localizedDescription)") }
            }
            await MainActor.run { isRunning = false }
        }
    }
}

import UniformTypeIdentifiers
