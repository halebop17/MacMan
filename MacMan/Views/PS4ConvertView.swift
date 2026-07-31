import SwiftUI

enum PS4Direction: String, CaseIterable, Identifiable {
    case build = "GP4 → PKG"
    case unpack = "PKG → GP4"

    var id: String { rawValue }

    var acceptedExtensions: [String] {
        switch self {
        case .build: return ["gp4"]
        case .unpack: return ["pkg"]
        }
    }

    var actionTitle: String {
        switch self {
        case .build: return "Build PKG"
        case .unpack: return "Unpack"
        }
    }

    var explanation: String {
        switch self {
        case .build:
            return "Packs the files listed in a GP4 project into an installable fake PKG. "
                 + "The game files must still be in the folders the GP4 points at."
        case .unpack:
            return "Extracts a PKG into a folder of loose files plus a GP4 project, "
                 + "so it can be edited and packed back up."
        }
    }
}

struct PS4ConvertView: View {
    @ObservedObject var detector: ToolDetector

    @State private var direction: PS4Direction = .build
    @State private var inputFiles: [URL] = []
    @State private var outputDir: URL? = nil
    @State private var passcode = ""
    @State private var isRunning = false
    @StateObject private var logBuffer = LogBuffer()
    @State private var currentTask: Task<Void, Never>? = nil
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    private var tool: PkgTool? {
        detector.tool(id: "pkgtool").flatMap { $0.executableURL.map { PkgTool(executableURL: $0) } }
    }

    private var needsRosetta: Bool {
        PkgTool.isAppleSilicon && !PkgTool.rosettaInstalled()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tool == nil, let managed = detector.tool(id: "pkgtool") {
                        MissingToolBanner(tool: managed, onInstall: { detector.install(toolID: "pkgtool") })
                    }
                    if needsRosetta { rosettaBanner }

                    Picker("Direction", selection: $direction) {
                        ForEach(PS4Direction.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: direction) { _, _ in inputFiles = [] }

                    DropZoneView(
                        acceptedExtensions: direction.acceptedExtensions,
                        droppedURLs: $inputFiles
                    )

                    GroupBox("Options") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(direction.explanation)
                                .font(.caption).foregroundStyle(.secondary)

                            if direction == .unpack {
                                HStack {
                                    Text("Passcode:").font(.callout).foregroundStyle(.secondary)
                                    TextField("Leave empty for fake PKGs", text: $passcode)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(.callout, design: .monospaced))
                                }
                                Text("Only retail PKGs need a 32-character passcode.")
                                    .font(.caption).foregroundStyle(.tertiary)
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
                        Button(direction.actionTitle) { convert() }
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
            Text("PS4 PKG Converter").font(.title2).bold()
            Text("Build and unpack PS4 packages using PkgTool (LibOrbisPkg)")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding()
    }

    // PkgTool has no arm64 build, so without Rosetta the process cannot even start.
    private var rosettaBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Rosetta 2 required").fontWeight(.semibold)
                Text("PkgTool is an Intel-only binary. Install Rosetta 2 in Terminal:")
                    .font(.caption).foregroundStyle(.secondary)
                Text("softwareupdate --install-rosetta --agree-to-license")
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
            Spacer()
        }
        .padding()
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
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
        let direction = direction
        let passcode = passcode.trimmingCharacters(in: .whitespaces)

        currentTask = Task {
            let log = logBuffer
            let total = Double(inputFiles.count)
            for (i, url) in inputFiles.enumerated() {
                if Task.isCancelled { break }
                await MainActor.run { statusMessage = "Processing \(url.lastPathComponent)…" }
                do {
                    switch direction {
                    case .build:
                        let produced = try await tool.buildPkg(
                            project: url,
                            outputDir: PkgTool.buildOutputDir(for: url, outputDir: outputDir)
                        ) { log.append($0) }
                        logBuffer.append("✓ \(produced.lastPathComponent)")
                    case .unpack:
                        let dir = PkgTool.projectOutputDir(for: url, outputDir: outputDir)
                        try await tool.makeProject(
                            pkg: url,
                            outputDir: dir,
                            passcode: passcode.isEmpty ? nil : passcode
                        ) { log.append($0) }
                        logBuffer.append("✓ \(dir.lastPathComponent)/\(PkgTool.generatedProjectName)")
                    }
                } catch {
                    logBuffer.append("✗ \(url.lastPathComponent): \(error.localizedDescription)")
                }
                await MainActor.run { progress = Double(i + 1) / total }
            }
            await MainActor.run { isRunning = false; statusMessage = Task.isCancelled ? "Cancelled" : "Done"; currentTask = nil }
        }
    }
}
