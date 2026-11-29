import SwiftUI

/// Check: compare games against a No-Intro or Redump DAT and say which are perfect.
///
/// First version (1.0): loose, uncompressed files and one DAT file at a time.
/// Looking inside CHD/RVZ/CSO and a whole DAT folder come with the Library update.
struct CheckView: View {
    @AppStorage("check.datPath") private var datPath = ""
    @State private var dat: DATIndex?
    @State private var datError: String?
    @State private var results: [CheckResult] = []
    @State private var isChecking = false
    @State private var checked = 0
    @State private var total = 0
    @State private var isTargeted = false
    @State private var task: Task<Void, Never>?
    @State private var showDATInfo = false

    var body: some View {
        Group {
            if dat == nil {
                noDATState
            } else if results.isEmpty && !isChecking {
                dropState
            } else {
                resultsState
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            guard dat != nil, !isChecking else { return false }
            Task {
                var urls: [URL] = []
                for provider in providers {
                    if let url = await DropZoneView.loadFileURL(from: provider) { urls.append(url) }
                }
                check(urls)
            }
            return true
        }
        .navigationTitle("Check")
        .navigationSubtitle(dat.map { "Compared with \($0.name)" } ?? "")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if dat != nil {
                    Button("Change DAT…", systemImage: "doc.badge.gearshape") { chooseDAT() }
                }
                if !results.isEmpty && !isChecking {
                    Button("Clear", systemImage: "xmark.circle") { results = [] }
                }
                if isChecking {
                    Button("Stop", systemImage: "stop.fill") { task?.cancel() }
                }
            }
        }
        .task { loadSavedDAT() }
    }

    // MARK: States

    private var noDATState: some View {
        VStack(spacing: 22) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Color.accentColor)
            VStack(spacing: 8) {
                Text("Check your games against the official lists").font(.title2).fontWeight(.semibold)
                HStack(spacing: 4) {
                    Text("MacMan needs a DAT file: a list of every known good copy of each game.")
                        .foregroundStyle(.secondary)
                    Button("What are DATs?") { showDATInfo.toggle() }
                        .buttonStyle(.link)
                        .popover(isPresented: $showDATInfo, arrowEdge: .bottom) { datInfo }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                datSourceRow(title: "Disc games", detail: "PS1, PS2, GameCube, Wii, Saturn…",
                             button: "Get Redump DATs", url: "http://redump.org/downloads/")
                datSourceRow(title: "Cartridge games", detail: "NES, SNES, Game Boy, GBA, DS…",
                             button: "Get No-Intro DATs", url: "https://datomatic.no-intro.org/")
            }
            .padding(16)
            .frame(width: 480)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            Button("Choose a DAT file…") { chooseDAT() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            if let datError {
                Text(datError).font(.callout).foregroundStyle(.red)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func datSourceRow(title: String, detail: String, button: String, url: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(button) { NSWorkspace.shared.open(URL(string: url)!) }
        }
    }

    private var datInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What are DATs?").font(.headline)
            Text("Lists of every known good copy of each game, made by preservation groups like No-Intro and Redump. MacMan compares your files against them to tell you which games are perfect, misnamed or damaged.")
                .fixedSize(horizontal: false, vertical: true)
            Text("They contain no games, just fingerprints. MacMan never uploads anything.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 320)
    }

    private var dropState: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
            Text("Drop games to check").font(.title2).fontWeight(.semibold)
            Text("Files or folders. Compressed files (CHD, RVZ, CSO) can be checked in a later update.")
                .foregroundStyle(.secondary)
            Button("or choose files…") { chooseFiles() }.buttonStyle(.link)
        }
        .frame(maxWidth: 620)
        .frame(height: 320)
        .frame(maxWidth: .infinity)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isTargeted ? Color.accentColor : Color.primary.opacity(0.15),
                              style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .frame(maxWidth: 620)
        )
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var resultsState: some View {
        let perfect = results.filter { $0.kind == .verified }.count
        let wrongName = results.filter { $0.kind == .wrongName }.count
        let unknown = results.filter { $0.kind == .notInDAT }.count
        let skipped = results.filter { $0.kind == .notChecked }.count
        let needsLook = results.filter { $0.kind != .verified }

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    if isChecking {
                        Text("Checking \(checked) of \(total)…").font(.title).bold()
                        ProgressView(value: Double(checked), total: Double(max(total, 1))).padding(.top, 6)
                    } else {
                        Text("\(perfect) of \(results.count) \(results.count == 1 ? "file is" : "files are") perfect")
                            .font(.title).bold()
                        Text(needsLook.isEmpty ? "Everything matches the list." : "\(needsLook.count) need a look.")
                            .foregroundStyle(.secondary)
                    }
                }

                if !results.isEmpty {
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            segment(perfect, .green, geo.size.width)
                            segment(wrongName, .blue, geo.size.width)
                            segment(unknown, .gray, geo.size.width)
                            segment(skipped, .gray.opacity(0.4), geo.size.width)
                        }
                    }
                    .frame(height: 10)
                    .clipShape(Capsule())

                    HStack(spacing: 12) {
                        statTile(perfect, "Verified", .green)
                        statTile(wrongName, "Wrong name", .blue)
                        statTile(unknown, "Not in this DAT", .gray)
                        statTile(skipped, "Not checked yet", .gray.opacity(0.5))
                    }
                }

                if !needsLook.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Needs a look").font(.callout).fontWeight(.semibold).foregroundStyle(.secondary)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                        Divider()
                        ForEach(needsLook) { result in
                            resultRow(result)
                            Divider()
                        }
                    }
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06)))
                }
            }
            .padding(28)
        }
    }

    private func segment(_ count: Int, _ color: Color, _ width: CGFloat) -> some View {
        let share = results.isEmpty ? 0 : CGFloat(count) / CGFloat(results.count)
        return color.frame(width: count == 0 ? 0 : max(4, width * share))
    }

    private func statTile(_ value: Int, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(value)").font(.title2).bold()
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    private func resultRow(_ result: CheckResult) -> some View {
        HStack(alignment: .top, spacing: 16) {
            HStack(spacing: 6) {
                Circle().fill(result.kind.color).frame(width: 8, height: 8)
                Text(result.kind.title).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 130, alignment: .leading)
            .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(result.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([result.url]) }
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: Work

    private func loadSavedDAT() {
        guard dat == nil, !datPath.isEmpty else { return }
        loadDAT(URL(fileURLWithPath: datPath))
    }

    private func chooseDAT() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.xml, .data]
        panel.prompt = "Use DAT"
        panel.message = "Choose a No-Intro or Redump DAT file (.dat or .xml)"
        if panel.runModal() == .OK, let url = panel.url { loadDAT(url) }
    }

    private func loadDAT(_ url: URL) {
        datError = nil
        Task {
            do {
                let index = try await Task.detached { try DATIndex(url: url) }.value
                dat = index
                datPath = url.path
                results = []
            } catch {
                datError = "Couldn't read that DAT file. Make sure it's a No-Intro or Redump XML DAT."
            }
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Check"
        if panel.runModal() == .OK { check(panel.urls) }
    }

    private static let notHashed: Set<String> = ["cue", "gdi", "m3u", "txt", "nfo", "jpg", "png", "dat", "xml", "sav", "srm"]
    private static let compressed: Set<String> = ["chd", "rvz", "gcz", "wia", "cso", "zso", "nsz", "xcz", "wua", "zip", "7z", "rar"]

    private func check(_ urls: [URL]) {
        guard let dat else { return }
        let files = GameDetector.expand(urls).filter { !Self.notHashed.contains($0.pathExtension.lowercased()) }
        results = []
        total = files.count
        checked = 0
        isChecking = true

        task = Task {
            for file in files {
                if Task.isCancelled { break }
                let result: CheckResult
                if Self.compressed.contains(file.pathExtension.lowercased()) {
                    result = CheckResult(url: file, kind: .notChecked, detail: "Looking inside compressed files comes in a later update")
                } else if let hashes = try? await RomVerifier.hash(url: file) {
                    result = dat.check(file, hashes: hashes)
                } else {
                    result = CheckResult(url: file, kind: .notChecked, detail: "Couldn't read this file")
                }
                results.append(result)
                checked += 1
            }
            isChecking = false
        }
    }
}

// MARK: - Model

struct CheckResult: Identifiable {
    enum Kind {
        case verified, wrongName, notInDAT, notChecked

        var title: String {
            switch self {
            case .verified: return "Verified"
            case .wrongName: return "Wrong name"
            case .notInDAT: return "Not in this DAT"
            case .notChecked: return "Not checked"
            }
        }

        var color: Color {
            switch self {
            case .verified: return .green
            case .wrongName: return .blue
            case .notInDAT: return .gray
            case .notChecked: return .gray.opacity(0.5)
            }
        }
    }

    let id = UUID()
    let url: URL
    let kind: Kind
    let detail: String
}

/// A DAT file indexed by hash, so checking thousands of files stays fast.
struct DATIndex: Sendable {
    let name: String
    private let bySHA1: [String: DATEntry]
    private let byMD5: [String: DATEntry]
    private let byCRC: [String: DATEntry]

    init(url: URL) throws {
        let dat = try RomVerifier.parseDAT(url: url)
        name = dat.header.isEmpty ? url.deletingPathExtension().lastPathComponent : dat.header
        var sha: [String: DATEntry] = [:], md5: [String: DATEntry] = [:], crc: [String: DATEntry] = [:]
        for entry in dat.entries {
            if let h = entry.sha1?.lowercased(), !h.isEmpty { sha[h] = sha[h] ?? entry }
            if let h = entry.md5?.lowercased(), !h.isEmpty { md5[h] = md5[h] ?? entry }
            if let h = entry.crc32?.lowercased(), !h.isEmpty { crc[h] = crc[h] ?? entry }
        }
        guard !dat.entries.isEmpty else {
            throw NSError(domain: "DAT", code: 3, userInfo: [NSLocalizedDescriptionKey: "No games in DAT"])
        }
        bySHA1 = sha
        byMD5 = md5
        byCRC = crc
    }

    func check(_ file: URL, hashes: RomHashes) -> CheckResult {
        let entry = bySHA1[hashes.sha1.lowercased()] ?? byMD5[hashes.md5.lowercased()] ?? byCRC[hashes.crc32.lowercased()]
        guard let entry else {
            return CheckResult(url: file, kind: .notInDAT, detail: "No match. Could be a hack, a translation or a bad dump.")
        }
        if entry.romName == file.lastPathComponent {
            return CheckResult(url: file, kind: .verified, detail: entry.gameName)
        }
        return CheckResult(url: file, kind: .wrongName, detail: "Official name: \(entry.romName)")
    }
}
