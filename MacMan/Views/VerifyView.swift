import SwiftUI
import UniformTypeIdentifiers

struct VerifyView: View {
    struct Result: Identifiable {
        let id = UUID()
        let url: URL
        let hashes: RomHashes
        let match: DATEntry?
    }

    @State private var inputFiles: [URL] = []
    @State private var datURL: URL? = nil
    @State private var datFile: DATFile? = nil
    @State private var results: [Result] = []
    @State private var errors: [String] = []
    @State private var isRunning = false
    @State private var progress: Double = 0
    @State private var statusMessage = ""
    @State private var datError: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DropZoneView(
                        acceptedExtensions: [],
                        droppedURLs: $inputFiles
                    )

                    GroupBox("DAT (optional)") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(datURL?.lastPathComponent ?? "No DAT loaded")
                                    .font(.callout)
                                    .foregroundStyle(datURL == nil ? .tertiary : .primary)
                                Spacer()
                                Button("Load DAT…") { loadDAT() }
                                if datURL != nil { Button("Clear") { clearDAT() } }
                            }
                            if let dat = datFile {
                                Text("\(dat.header) — \(dat.entries.count) entries")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if let err = datError {
                                Text(err).font(.caption).foregroundStyle(.red)
                            }
                            Text("No-Intro and Redump DATs are XML files listing every known ROM with its hashes. Drop one in to identify your files.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }

                    if isRunning {
                        ProgressView(value: progress).progressViewStyle(.linear)
                        Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                    }

                    if !results.isEmpty {
                        GroupBox("Results") {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(results) { result in resultRow(result) }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    if !errors.isEmpty {
                        GroupBox("Errors") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(errors.enumerated()), id: \.offset) { _, message in
                                    Text(message)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.red)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    HStack {
                        Spacer()
                        Button("Clear") { inputFiles = []; results = []; errors = []; statusMessage = "" }.disabled(isRunning)
                        Button("Verify") { verify() }
                            .buttonStyle(.borderedProminent)
                            .disabled(inputFiles.isEmpty || isRunning)
                    }
                }
                .padding()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ROM Verifier").font(.title2).bold()
            Text("Compute CRC32 / MD5 / SHA-1 hashes and identify ROMs against a No-Intro or Redump DAT")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding()
    }

    @ViewBuilder
    private func resultRow(_ result: Result) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: result.match != nil ? "checkmark.seal.fill" : "questionmark.circle")
                    .foregroundStyle(result.match != nil ? .green : .orange)
                Text(result.url.lastPathComponent).fontWeight(.medium)
            }
            if let m = result.match {
                Text("Matched: \(m.gameName)")
                    .font(.caption).foregroundStyle(.green)
                Text("ROM: \(m.romName)")
                    .font(.caption).foregroundStyle(.secondary)
            } else if datFile != nil {
                Text("No match in loaded DAT")
                    .font(.caption).foregroundStyle(.orange)
            }
            Group {
                Text("CRC32: \(result.hashes.crc32)")
                Text("MD5:   \(result.hashes.md5)")
                Text("SHA-1: \(result.hashes.sha1)")
            }
            .font(.caption.monospaced()).foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }

    private func loadDAT() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true; panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let xml = UTType(filenameExtension: "dat") { panel.allowedContentTypes = [xml, .xml] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        datURL = url
        datError = nil
        do {
            datFile = try RomVerifier.parseDAT(url: url)
        } catch {
            datFile = nil
            datError = "Could not parse DAT: \(error.localizedDescription)"
        }
    }

    private func clearDAT() {
        datURL = nil; datFile = nil; datError = nil
    }

    private func verify() {
        isRunning = true; results = []; errors = []; progress = 0
        let files = inputFiles
        let dat = datFile
        Task {
            let total = Double(files.count)
            for (i, url) in files.enumerated() {
                await MainActor.run { statusMessage = "Hashing \(url.lastPathComponent)…" }
                do {
                    let hashes = try await RomVerifier.hash(url: url) { p in
                        Task { @MainActor in
                            progress = (Double(i) + p) / total
                        }
                    }
                    let match = dat?.match(hashes)
                    await MainActor.run {
                        results.append(Result(url: url, hashes: hashes, match: match))
                    }
                } catch {
                    await MainActor.run { errors.append("✗ \(url.lastPathComponent): \(error.localizedDescription)") }
                }
                await MainActor.run { progress = Double(i + 1) / total }
            }
            await MainActor.run { isRunning = false; statusMessage = "Done" }
        }
    }
}
