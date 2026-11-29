import SwiftUI
import UniformTypeIdentifiers

/// Check: compare games against every DAT in the library and say which are
/// perfect, misnamed, unknown, duplicated or damaged.
struct CheckView: View {
    @EnvironmentObject private var model: CheckModel
    @State private var isTargeted = false
    @State private var showDATInfo = false
    @State private var filter: LibraryResult.Kind?
    @State private var showDATs = false

    var body: some View {
        Group {
            switch model.libraryState {
            case .loading(let message):
                VStack(spacing: 12) { ProgressView(); Text(message).foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .empty, .failed:
                noDATState
            case .ready:
                if model.results.isEmpty && !model.isChecking { dropState } else { resultsState }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            Task {
                var urls: [URL] = []
                for provider in providers {
                    if let url = await DropZoneView.loadFileURL(from: provider) { urls.append(url) }
                }
                // DAT files dropped here go into the library; anything else gets checked.
                let dats = urls.filter { ["dat", "xml"].contains($0.pathExtension.lowercased()) }
                if !dats.isEmpty || model.libraryState != .ready {
                    model.importDATs(dats.isEmpty ? urls : dats)
                } else {
                    model.check(urls)
                }
            }
            return true
        }
        .navigationTitle("Check")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.library?.dats.isEmpty == false {
                    Button("Your DATs", systemImage: "doc.text.magnifyingglass") { showDATs.toggle() }
                        .help("See and manage the DATs MacMan compares against")
                        .popover(isPresented: $showDATs, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Your DATs").font(.headline)
                                ScrollView { DATListView() }.frame(maxHeight: 320)
                                HStack {
                                    Button("Add DAT files…") { chooseDATs() }
                                    Spacer()
                                    Link("Get Redump DATs", destination: URL(string: "http://redump.org/downloads/")!)
                                        .font(.callout)
                                }
                            }
                            .padding(16)
                            .frame(width: 520)
                        }
                }
                if model.isChecking {
                    Button("Stop", systemImage: "stop.fill") { model.stop() }
                } else if !model.results.isEmpty {
                    Button("Check more…", systemImage: "plus") { chooseFiles() }
                    Button("Clear", systemImage: "xmark.circle") { model.clear() }
                }
            }
        }
        .task {
            if model.library == nil { model.loadLibrary() }
        }
        .alert("Check", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }

    private var subtitle: String {
        guard let lib = model.library, !lib.dats.isEmpty else { return "" }
        return "\(lib.dats.count) DATs · \(lib.gameCount.formatted()) games"
    }

    // MARK: No DATs yet

    private var noDATState: some View {
        VStack(spacing: 22) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Color.accentColor)
            VStack(spacing: 8) {
                Text("Check your games against the official lists").font(.title2).fontWeight(.semibold)
                HStack(spacing: 4) {
                    Text("MacMan needs DAT files: lists of every known good copy of each game.")
                        .foregroundStyle(.secondary)
                    Button("What are DATs?") { showDATInfo.toggle() }
                        .buttonStyle(.link)
                        .popover(isPresented: $showDATInfo, arrowEdge: .bottom) { datInfo }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                sourceRow(title: "Disc games", detail: "PS1, PS2, GameCube, Wii, Saturn…",
                          button: "Get Redump DATs", url: "http://redump.org/downloads/")
                Divider()
                sourceRow(title: "Cartridge games", detail: "NES, SNES, Game Boy, GBA, DS… Download the daily pack (a .zip).",
                          button: "Get No-Intro DATs", url: "https://datomatic.no-intro.org/index.php?page=download&s=64&op=daily")
            }
            .padding(16)
            .frame(width: 520)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            VStack(spacing: 8) {
                Button("Add DAT files…") { chooseDATs() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                Text("Or drop .dat files or a No-Intro .zip here. You only do this once.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if case .failed(let why) = model.libraryState {
                Text(why).font(.callout).foregroundStyle(.red)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isTargeted ? Color.accentColor.opacity(0.05) : .clear)
    }

    private func sourceRow(title: String, detail: String, button: String, url: String) -> some View {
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

    // MARK: Ready to check

    private var dropState: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            Button(action: chooseFiles) {
                VStack(spacing: 14) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 34))
                        .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                    Text("Drop games to check").font(.title2).fontWeight(.semibold)
                    Text("Files, folders, archives, CHD, RVZ and CSO. Nothing is changed until you say so.")
                        .foregroundStyle(.secondary)
                    Text("or choose files…").foregroundStyle(Color.accentColor)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 320)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(isTargeted ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.02)))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(isTargeted ? Color.accentColor : Color.primary.opacity(0.15),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 620)
            .padding(32)
            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Results

    private func count(_ kind: LibraryResult.Kind) -> Int { model.results.filter { $0.kind == kind }.count }

    private var resultsState: some View {
        let perfect = count(.verified)
        let needsLook = model.results.filter { $0.kind != .verified }
        let shown = filter.map { kind in needsLook.filter { $0.kind == kind } } ?? needsLook
        let renamable = model.renamable.count

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .lastTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        if model.isChecking {
                            Text("Checking \(model.checked) of \(model.total)…").font(.title).bold()
                            Text("Compressed files are unpacked to a scratch folder to be checked, so large discs take a while.")
                                .foregroundStyle(.secondary)
                        } else {
                            Text("\(perfect) of \(model.results.count) \(model.results.count == 1 ? "game is" : "games are") perfect")
                                .font(.title).bold()
                            if let summary = model.fixSummary {
                                Label(summary, systemImage: "checkmark.circle")
                                    .foregroundStyle(.green)
                                    .padding(.bottom, 2)
                            }
                            Text(needsLook.isEmpty ? "Everything matches your DATs." :
                                 renamable > 0 ? "\(needsLook.count) need a look. \(renamable) can be fixed in one click." :
                                 "\(needsLook.count) need a look.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if !model.isChecking && renamable > 0 {
                        Button("Fix \(renamable) \(renamable == 1 ? "name" : "names")") { model.fixNames() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    }
                }

                if model.isChecking {
                    ProgressView(value: Double(model.checked), total: Double(max(model.total, 1)))
                }

                if !model.results.isEmpty {
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(LibraryResult.Kind.allCases, id: \.self) { kind in
                                let n = count(kind)
                                if n > 0 {
                                    kind.color.frame(width: max(4, geo.size.width * CGFloat(n) / CGFloat(model.results.count) - 2))
                                }
                            }
                        }
                    }
                    .frame(height: 10)
                    .clipShape(Capsule())

                    HStack(spacing: 10) {
                        ForEach(LibraryResult.Kind.allCases.filter { $0 != .notChecked || count(.notChecked) > 0 }, id: \.self) { kind in
                            tile(kind)
                        }
                    }
                }

                if !shown.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(filter.map { $0.title } ?? "Needs a look").font(.callout).fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if filter != nil { Button("Show all") { filter = nil }.buttonStyle(.link).font(.callout) }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        Divider()
                        ForEach(shown) { result in
                            row(result)
                            Divider()
                        }
                    }
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06)))
                }

                if !model.isChecking && !model.missing.isEmpty {
                    missingSection
                }
            }
            .padding(28)
        }
    }

    private func tile(_ kind: LibraryResult.Kind) -> some View {
        Button {
            filter = (filter == kind || kind == .verified) ? nil : kind
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(count(kind))").font(.title2).bold()
                HStack(spacing: 6) {
                    Circle().fill(kind.color).frame(width: 8, height: 8)
                    Text(kind.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.primary.opacity(filter == kind ? 0.09 : 0.04), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ result: LibraryResult) -> some View {
        HStack(alignment: .top, spacing: 16) {
            HStack(spacing: 6) {
                Circle().fill(result.kind.color).frame(width: 8, height: 8)
                Text(result.kind.title).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 120, alignment: .leading)
            .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.item.primaryURL.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(result.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if result.kind == .wrongName && !result.renames.isEmpty {
                Button("Rename") { model.fixNames(result) }.controlSize(.small)
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([result.item.primaryURL]) }
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var missingSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Missing from your collection").font(.callout).fontWeight(.semibold).foregroundStyle(.secondary)
                .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            ForEach(model.missing) { m in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.datName).fontWeight(.medium)
                        Text("You have \(m.have) of \(m.total.formatted()) · \(m.missingGames.count.formatted()) missing")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !m.missingGames.isEmpty {
                        Button("Export fixdat…") { model.exportFixdat(m) }.controlSize(.small)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                Divider()
            }
        }
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06)))
    }

    // MARK: Pickers

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Check"
        if panel.runModal() == .OK { model.check(panel.urls) }
    }

    private func chooseDATs() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose .dat files, or the No-Intro daily pack (.zip)"
        if panel.runModal() == .OK { model.importDATs(panel.urls) }
    }
}

extension LibraryResult.Kind {
    var color: Color {
        switch self {
        case .verified: return .green
        case .wrongName: return .blue
        case .notInDATs: return .gray
        case .duplicate: return .orange
        case .damaged: return .red
        case .notChecked: return .gray.opacity(0.4)
        }
    }
}
