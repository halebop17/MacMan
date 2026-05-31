import SwiftUI

struct NKitConvertView: View {
    @ObservedObject var detector: ToolDetector

    enum Mode: String, CaseIterable, Identifiable {
        case toNKit = "To NKit"
        case toISO = "Recover to ISO"
        case verify = "Verify"
        var id: String { rawValue }
    }

    @State private var inputFiles: [URL] = []
    @State private var mode: Mode = .toNKit
    @State private var isRunning = false
    @StateObject private var logBuffer = LogBuffer()
    @State private var currentTask: Task<Void, Never>? = nil
    @State private var progress: Double = 0
    @State private var statusMessage = ""

    private var monoURL: URL? { NKitTool.findMono() }

    private var tool: NKitTool? {
        guard let mono = monoURL,
              let exe = detector.tool(id: "nkit")?.executableURL else { return nil }
        return NKitTool(monoURL: mono, exeURL: exe)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if monoURL == nil {
                        monoMissingBanner
                    } else if tool == nil, let managed = detector.tool(id: "nkit") {
                        MissingToolBanner(tool: managed, onInstall: nil)
                    }

                    DropZoneView(
                        acceptedExtensions: ["iso", "gcm"],
                        droppedURLs: $inputFiles
                    )

                    GroupBox("Mode") {
                        Picker("", selection: $mode) {
                            ForEach(Mode.allCases) { m in Text(m.rawValue).tag(m) }
                        }
                        .pickerStyle(.segmented)
                        .padding(.vertical, 4)
                    }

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
                        Button(actionLabel) { runNKit() }
                            .buttonStyle(.borderedProminent)
                            .disabled(inputFiles.isEmpty || tool == nil || isRunning)
                    }
                }
                .padding()
            }
        }
    }

    private var actionLabel: String {
        switch mode {
        case .toNKit: return "Convert to NKit"
        case .toISO: return "Recover ISO"
        case .verify: return "Verify"
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("NKit Converter").font(.title2).bold()
            Text("Convert GameCube/Wii images to NKit lossless preservation format")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding()
    }

    private var monoMissingBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Mono not found").fontWeight(.medium)
                Text("NKit is a .NET tool. Install Mono with: brew install mono")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.orange.opacity(0.3)))
    }

    private func runNKit() {
        guard let tool else { return }
        isRunning = true; logBuffer.clear(); progress = 0
        currentTask = Task {
            let log = logBuffer
            let total = Double(inputFiles.count)
            for (i, url) in inputFiles.enumerated() {
                if Task.isCancelled { break }
                let op: NKitOperation
                switch mode {
                case .toNKit: op = .convertToNKit(input: url)
                case .toISO: op = .recoverToISO(input: url)
                case .verify: op = .verify(input: url)
                }
                await MainActor.run { statusMessage = "Processing \(url.lastPathComponent)…" }
                do {
                    try await tool.run(operation: op) { log.append($0) }
                    logBuffer.append("✓ \(url.lastPathComponent)")
                } catch {
                    logBuffer.append("✗ \(url.lastPathComponent): \(error.localizedDescription)")
                }
                await MainActor.run { progress = Double(i + 1) / total }
            }
            await MainActor.run { isRunning = false; statusMessage = Task.isCancelled ? "Cancelled" : "Done"; currentTask = nil }
        }
    }
}
