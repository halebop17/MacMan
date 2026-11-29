import SwiftUI
import UniformTypeIdentifiers

/// Convert: drop games, see what each becomes, press one button.
struct ConvertView: View {
    @EnvironmentObject private var engine: ConvertEngine
    @EnvironmentObject private var detector: ToolDetector
    @State private var isTargeted = false
    @State private var showOptions = false

    @AppStorage(ConvertSettings.Key.trashOriginals) private var trashOriginals = ConvertSettings.defaultTrashOriginals
    @AppStorage(ConvertSettings.Key.outputFolder) private var outputFolder = ""

    var body: some View {
        Group {
            switch engine.phase {
            case .empty:
                EmptyDropView(isTargeted: isTargeted, safetyLine: trashOriginals
                              ? "Originals go to the Trash only after each new file is verified."
                              : "Your originals are always kept.",
                              choose: chooseFiles)
            case .scanning(let message):
                VStack(spacing: 12) {
                    ProgressView()
                    Text(message).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready, .running, .done:
                listContent
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            guard engine.phase != .running else { return false }
            Task {
                var urls: [URL] = []
                for provider in providers {
                    if let url = await DropZoneView.loadFileURL(from: provider) { urls.append(url) }
                }
                // Dropping onto a finished batch starts a fresh list.
                if engine.phase == .done { engine.clear() }
                engine.add(urls)
            }
            return true
        }
        .navigationTitle("Convert")
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .sheet(isPresented: $showOptions) { OptionsSheet() }
    }

    private var subtitle: String {
        guard !engine.items.isEmpty else { return "" }
        let total = engine.items.reduce(Int64(0)) { $0 + $1.game.totalBytes }
        let count = engine.items.count
        return "\(count) \(count == 1 ? "game" : "games") · \(Bytes.string(total))"
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            switch engine.phase {
            case .ready:
                Button("Add more…", systemImage: "plus") { chooseFiles() }
                Button("Clear", systemImage: "xmark.circle") { engine.clear() }
            case .running:
                Button(engine.isPaused ? "Resume" : "Pause",
                       systemImage: engine.isPaused ? "play.fill" : "pause.fill") { engine.isPaused.toggle() }
                    .help(engine.isPaused ? "Continue with the next game" : "Pause after the current game")
                Button("Stop", systemImage: "stop.fill") { engine.stop() }
                    .help("Stop now. The game being converted is left as it was.")
            default:
                EmptyView()
            }
        }
    }

    // MARK: List

    private var listContent: some View {
        VStack(spacing: 0) {
            if engine.phase == .running { runningHeader }
            if engine.phase == .done { doneHeader }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(engine.items) { item in
                        ConvertRow(item: item)
                        Divider().padding(.leading, 20)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }

            Divider()
            footer
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if engine.phase == .running {
                Label("You'll get a notification when it's done. Progress also shows on the Dock icon.",
                      systemImage: "bell")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                Label {
                    ViewThatFits(in: .horizontal) {
                        Text("\(originalsLine)  ·  \(placeLine)")
                        Text(originalsLine)
                    }
                } icon: {
                    Image(systemName: "checkmark.shield").foregroundStyle(.green)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Spacer()
                if engine.phase == .ready {
                    let saving = engine.estimatedSaving
                    if saving > 0 {
                        Text("Saves about \(Bytes.string(saving))")
                            .fontWeight(.semibold)
                            .foregroundStyle(.green)
                    }
                    Button("Options") { showOptions = true }
                        .controlSize(.large)
                    let count = engine.convertibleItems.count
                    Button(count == 0 ? "Convert" : "Convert \(count) \(count == 1 ? "game" : "games")") {
                        engine.start()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(count == 0)
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 64)
        .background(.bar)
    }

    private var originalsLine: String {
        trashOriginals ? "Originals go to the Trash after each file is verified." : "Originals are kept."
    }

    private var placeLine: String {
        outputFolder.isEmpty
            ? "Saved next to the originals."
            : "Saved to \(URL(fileURLWithPath: outputFolder).lastPathComponent)."
    }

    // MARK: Running and done headers

    private var runningHeader: some View {
        let batch = engine.batchItems
        let done = engine.batchDoneCount
        let current = engine.currentID.flatMap { engine.progress[$0] } ?? 0
        let fraction = batch.isEmpty ? 0 : (Double(done) + current) / Double(batch.count)
        let saved = batch.reduce(Int64(0)) { total, item in
            guard item.status == .verified, let out = item.outputBytes else { return total }
            return total + max(0, item.game.totalBytes - out)
        }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(engine.isPaused ? "Paused" : "Converting \(min(done + 1, batch.count)) of \(batch.count)")
                        .font(.title).bold()
                    Text(engine.isPaused
                         ? "MacMan continues with the next game when you press Resume."
                         : "You can close this window; MacMan keeps going.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Bytes.string(saved)).font(.title).bold().foregroundStyle(.green)
                    Text("saved so far").font(.caption).foregroundStyle(.secondary)
                }
            }
            ProgressView(value: fraction)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var doneHeader: some View {
        let batch = engine.batchItems
        let verified = batch.filter { $0.status == .verified }
        let needLook = batch.filter { if case .failed = $0.status { return true } else { return false } }.count
        let saved = engine.lastReport?.bytesSaved ?? 0

        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: needLook == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(needLook == 0 ? .green : .orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(needLook == 0 ? "All done" : "Done. \(needLook) \(needLook == 1 ? "game needs" : "games need") a look")
                    .font(.title).bold()
                Text("\(verified.count) converted and verified · saved \(Bytes.string(saved))")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !verified.isEmpty {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(verified.compactMap(\.outputURL))
                }
            }
            if engine.lastReport != nil {
                Button("Export report…") { exportReport() }
            }
            Button("Convert more") { engine.clear() }
                .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: Actions

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose games, folders or archives"
        if panel.runModal() == .OK { engine.add(panel.urls) }
    }

    private func exportReport() {
        guard let report = engine.lastReport else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "MacMan report.csv"
        if panel.runModal() == .OK, let url = panel.url {
            try? report.csv().write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - Empty state

private struct EmptyDropView: View {
    let isTargeted: Bool
    let safetyLine: String
    let choose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            Button(action: choose) {
                VStack(spacing: 18) {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.8)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 72, height: 72)
                        .overlay(Image(systemName: "arrow.down.to.line").font(.system(size: 30, weight: .semibold)).foregroundStyle(.white))
                        .shadow(color: Color.accentColor.opacity(0.35), radius: 14, y: 8)
                    VStack(spacing: 6) {
                        Text("Drop games here").font(.title2).fontWeight(.semibold)
                        Text("Files, folders or archives. MacMan works out the rest.")
                            .foregroundStyle(.secondary)
                    }
                    Text("or choose files…").foregroundStyle(Color.accentColor)
                }
                .frame(maxWidth: 620)
                .frame(height: 380)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(isTargeted ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.02))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(isTargeted ? Color.accentColor : Color.primary.opacity(0.15),
                                      style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 620)
            .padding(32)
            Spacer(minLength: 24)
            Label(safetyLine, systemImage: "checkmark.shield")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Row

private struct ConvertRow: View {
    @EnvironmentObject private var engine: ConvertEngine
    @EnvironmentObject private var detector: ToolDetector
    let item: ConvertItem
    @State private var showInfo = false
    @State private var showLog = false

    var body: some View {
        HStack(spacing: 16) {
            SystemBadge(system: item.game.system)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.game.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(item.game.name)
                Text(meta).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            formatCell.frame(width: 210, alignment: .leading)
            statusCell.frame(width: 190, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.outputURL ?? item.game.primaryURL]) }
            if engine.phase == .ready {
                Button("Remove from list") { engine.remove(item.id) }
            }
        }
    }

    private var meta: String {
        var parts = [item.game.system.displayName]
        if let disc = item.game.discNumber { parts.append("Disc \(disc)") }
        if let archive = item.game.sourceArchive { parts.append("from a .\(archive.pathExtension.lowercased())") }
        return parts.joined(separator: " · ")
    }

    // MARK: FROM → TO

    @ViewBuilder
    private var formatCell: some View {
        let keeps = FormatCatalog.keepsByDefault(item.game)
        HStack(spacing: 8) {
            Text(item.game.format.label).foregroundStyle(.secondary)
            if !item.options.isEmpty {
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                if item.status == .ready && (item.options.count > 1 || keeps) {
                    Menu {
                        if keeps {
                            menuButton(nil, title: "Keep as \(item.game.format.label) · already the best format")
                            Divider()
                        }
                        ForEach(item.options, id: \.self) { option in
                            menuButton(option, title: "\(option.label) · \(option.purpose)")
                        }
                        if !keeps {
                            Divider()
                            Text("MacMan remembers your pick for \(item.game.system.displayName) games.")
                        }
                    } label: {
                        Text(item.target?.label ?? "Keep").fontWeight(.semibold)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                } else if let target = item.target {
                    Text(target.label).fontWeight(.semibold)
                }
                if let target = item.target {
                    Button {
                        showInfo.toggle()
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("What's \(target.label)?")
                    .popover(isPresented: $showInfo, arrowEdge: .bottom) {
                        FormatInfo(target: target)
                    }
                }
            }
        }
    }

    private func menuButton(_ option: TargetFormat?, title: String) -> some View {
        Button {
            engine.setTarget(option, for: item.id)
        } label: {
            if option == item.target {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    // MARK: Status

    @ViewBuilder
    private var statusCell: some View {
        switch item.status {
        case .ready:
            if let blocker = engine.blocker(for: item) {
                BlockerView(blocker: blocker, system: item.game.system)
            } else if let estimate = item.estimatedBytes {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(FormatCatalog.savingPhrase(ratio: Double(estimate) / Double(max(item.game.totalBytes, 1))))
                        .fontWeight(.medium)
                        .foregroundStyle(estimate < item.game.totalBytes ? .green : .secondary)
                    Text("\(Bytes.string(item.game.totalBytes)) → ~\(Bytes.string(estimate))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        case .waiting:
            Text("Waiting").foregroundStyle(.secondary)
        case .working(let what):
            let p = engine.progress[item.id]
            VStack(alignment: .trailing, spacing: 6) {
                Text(p.map { "\(what) · \(Int($0 * 100))%" } ?? "\(what)…")
                    .fontWeight(.medium).foregroundStyle(Color.accentColor)
                if let p {
                    ProgressView(value: p).frame(width: 170)
                } else {
                    ProgressView().progressViewStyle(.linear).frame(width: 170)
                }
            }
        case .verifying:
            VStack(alignment: .trailing, spacing: 6) {
                Text("Verifying…").fontWeight(.medium).foregroundStyle(Color.accentColor)
                ProgressView().progressViewStyle(.linear).frame(width: 170)
            }
        case .verified:
            VStack(alignment: .trailing, spacing: 3) {
                Label("Verified", systemImage: "checkmark.circle.fill")
                    .fontWeight(.medium).foregroundStyle(.green)
                Text(doneDetail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        case .skipped(let why):
            Text(why).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(2)
        case .failed(let why):
            VStack(alignment: .trailing, spacing: 3) {
                Label("Didn't convert", systemImage: "exclamationmark.circle.fill")
                    .fontWeight(.medium).foregroundStyle(.red)
                Button(why) { showLog = true }
                    .buttonStyle(.plain)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing)
                    .help("Show details")
                    .popover(isPresented: $showLog) { LogPopover(log: engine.log(for: item.id)) }
            }
        case .cancelled:
            Text("Stopped. Original untouched").foregroundStyle(.secondary)
        }
    }

    private var doneDetail: String {
        let sizes = "\(Bytes.string(item.game.totalBytes)) → \(Bytes.string(item.outputBytes ?? 0))"
        return item.originalsTrashed ? "\(sizes) · original in Trash" : sizes
    }
}

private struct SystemBadge: View {
    let system: GameSystem
    var body: some View {
        Text(system.badge)
            .font(.system(size: 10.5, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(.primary.opacity(0.85))
            .frame(width: 54, height: 24)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct FormatInfo: View {
    let target: TargetFormat
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What's \(target.label)?").font(.headline)
            Text(target.explanation).fixedSize(horizontal: false, vertical: true)
            if let works = target.worksWith {
                Text("Works in \(works).").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 300)
    }
}

private struct LogPopover: View {
    let log: LogBuffer?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Details").font(.headline)
            ScrollView {
                Text((log?.lines.suffix(80) ?? []).joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 220)
        }
        .padding(14)
        .frame(width: 460)
    }
}

// MARK: - Blockers

private struct BlockerView: View {
    @EnvironmentObject private var detector: ToolDetector
    let blocker: Blocker
    let system: GameSystem
    @AppStorage("nszKeysPath") private var keysPath = ""

    var body: some View {
        switch blocker {
        case .notConvertible(let reason):
            Text(reason)
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing).lineLimit(2)
        case .missingTool(let tool):
            action(note: "\(system.displayName) needs \(tool.displayName)") { toolButton(tool) }
        case .needsJava:
            action(note: "Wii U games need Java") {
                Button("Get Java") { NSWorkspace.shared.open(URL(string: "https://adoptium.net/")!) }
            }
        case .needsKeys:
            action(note: "Needs your own prod.keys") {
                Button("Choose…") { chooseKeys() }
            }
        case .needsAppleSilicon:
            Text("Switch games need an Apple Silicon Mac")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }

    private func action<B: View>(note: String, @ViewBuilder button: () -> B) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            button().controlSize(.small)
            Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    @ViewBuilder
    private func toolButton(_ tool: ManagedTool) -> some View {
        if case .installing = tool.status {
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Installing…") }
        } else if case .downloadApp(let url, _) = tool.installMethod {
            Button("Get \(tool.id == "dolphin-tool" ? "Dolphin" : tool.displayName)") {
                if let u = URL(string: url) { NSWorkspace.shared.open(u) }
            }
        } else {
            Button("Install") { detector.install(toolID: tool.id) }
        }
    }

    private func chooseKeys() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.prompt = "Use Keys"
        panel.message = "Choose your prod.keys file. MacMan only remembers where it is."
        if panel.runModal() == .OK, let url = panel.url { keysPath = url.path }
    }
}

// MARK: - Options

struct OptionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ConvertSettings.Key.compression) private var compression: CompressionLevel = .standard
    @AppStorage(ConvertSettings.Key.trashOriginals) private var trashOriginals = ConvertSettings.defaultTrashOriginals
    @AppStorage(ConvertSettings.Key.conflict) private var conflict: ConflictPolicy = .overwriteIfBroken
    @AppStorage(ConvertSettings.Key.outputFolder) private var outputFolder = ""

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Compression", selection: $compression) {
                        ForEach(CompressionLevel.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text("“Smallest” saves a little more space on CHD and RVZ, but a few older emulators can't open those files.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section {
                    Picker("Save new files", selection: saveChoice) {
                        Text("Next to originals").tag(0)
                        Text("In a folder…").tag(1)
                    }
                    .pickerStyle(.segmented)
                    if !outputFolder.isEmpty {
                        HStack {
                            Image(systemName: "folder").foregroundStyle(.secondary)
                            Text(outputFolder).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                            Spacer()
                            Button("Change…") { chooseFolder() }.controlSize(.small)
                        }
                        .font(.callout)
                    }
                }

                Section {
                    Toggle(isOn: $trashOriginals) {
                        Text("Move originals to the Trash")
                        Text("Only after the new file is checked and matches.")
                    }
                    Picker("If the file already exists", selection: $conflict) {
                        ForEach(ConflictPolicy.allCases) { Text($0.title).tag($0) }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack {
                Text("Everything else is set for you.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var saveChoice: Binding<Int> {
        Binding(
            get: { outputFolder.isEmpty ? 0 : 1 },
            set: { choice in
                if choice == 0 { outputFolder = "" } else { chooseFolder() }
            }
        )
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        if panel.runModal() == .OK, let url = panel.url { outputFolder = url.path }
    }
}
