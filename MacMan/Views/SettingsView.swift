import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            SystemsSettingsView()
                .tabItem { Label("Systems", systemImage: "gamecontroller") }
            LibrarySettingsView()
                .tabItem { Label("Library", systemImage: "books.vertical") }
            KeysSettingsView()
                .tabItem { Label("Keys", systemImage: "key") }
            AutomationSettingsView()
                .tabItem { Label("Automation", systemImage: "gearshape.2") }
        }
        .frame(width: 660, height: 620)
    }
}

// MARK: - Systems

/// Tool status per system ("Wii U: needs Java") instead of per binary.
struct SystemsSettingsView: View {
    @EnvironmentObject private var detector: ToolDetector
    @AppStorage("nszKeysPath") private var keysPath = ""
    @State private var showTools = false

    private struct Row: Identifiable {
        let id: String
        let name: String
        let status: Status
    }

    private enum Status {
        case ready
        case installing
        case needsTool(ManagedTool)
        case needsJava
        case needsKeys
        case needsAppleSilicon
    }

    private var rows: [Row] {
        [
            Row(id: "cd", name: "PlayStation · Saturn · Sega CD · Dreamcast", status: toolStatus("chdman")),
            Row(id: "dvd", name: "PlayStation 2 · PSP", status: toolStatus("chdman")),
            Row(id: "nintendo", name: "GameCube · Wii", status: toolStatus("dolphin-tool")),
            Row(id: "wiiu", name: "Wii U", status: WiiUTool.findJava() == nil ? .needsJava : toolStatus("jwudtool")),
            Row(id: "switch", name: "Switch", status: switchStatus),
            Row(id: "carts", name: "Cartridge systems (Check only)", status: .ready),
        ]
    }

    private func toolStatus(_ id: String) -> Status {
        guard let tool = detector.tool(id: id) else { return .ready }
        switch tool.status {
        case .found: return .ready
        case .installing: return .installing
        default: return .needsTool(tool)
        }
    }

    private var switchStatus: Status {
        if !NszTool.isAppleSilicon { return .needsAppleSilicon }
        if case .needsTool(let t) = toolStatus("nsz") { return .needsTool(t) }
        if ConvertEngine.switchKeysURL() == nil { return .needsKeys }
        return .ready
    }

    var body: some View {
        let ready = rows.filter { if case .ready = $0.status { return true } else { return false } }.count
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Systems").font(.title2).bold()
                    Text("What MacMan can handle right now. Missing pieces install with one click.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(ready) of \(rows.count) ready").font(.callout).foregroundStyle(ready == rows.count ? .green : .secondary)
            }

            VStack(spacing: 0) {
                ForEach(rows) { row in
                    HStack {
                        Text(row.name).fontWeight(.medium)
                        Spacer()
                        statusLabel(row.status).frame(width: 190, alignment: .leading)
                        actionButton(row.status).frame(width: 110, alignment: .trailing)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    if row.id != rows.last?.id { Divider() }
                }
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))

            Spacer()
            HStack {
                Label("MacMan never includes or downloads keys.", systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Show individual tools…") { showTools = true }
            }
        }
        .padding(24)
        .sheet(isPresented: $showTools) {
            VStack(spacing: 0) {
                ToolStatusView(detector: detector)
                Divider()
                HStack {
                    Spacer()
                    Button("Done") { showTools = false }.keyboardShortcut(.defaultAction)
                }
                .padding(12)
            }
            .frame(width: 720, height: 560)
        }
        .onAppear { detector.refresh() }
    }

    @ViewBuilder
    private func statusLabel(_ status: Status) -> some View {
        switch status {
        case .ready: dot("Ready", .green)
        case .installing: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Installing…").font(.callout) }
        case .needsTool(let t): dot("Needs \(t.id == "dolphin-tool" ? "Dolphin" : t.displayName)", .orange)
        case .needsJava: dot("Needs Java", .orange)
        case .needsKeys: dot("Needs your prod.keys", .orange)
        case .needsAppleSilicon: dot("Needs an Apple Silicon Mac", .secondary)
        }
    }

    private func dot(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.callout).foregroundStyle(color == .green ? .primary : .secondary)
        }
    }

    @ViewBuilder
    private func actionButton(_ status: Status) -> some View {
        switch status {
        case .needsTool(let tool):
            if case .downloadApp(let url, _) = tool.installMethod {
                Button("Get…") { if let u = URL(string: url) { NSWorkspace.shared.open(u) } }
            } else {
                Button("Install") { detector.install(toolID: tool.id) }
            }
        case .needsJava:
            Button("Get Java") { NSWorkspace.shared.open(URL(string: "https://adoptium.net/")!) }
        case .needsKeys:
            Button("Choose…") { KeysSettingsView.chooseSwitchKeys { keysPath = $0.path } }
        default:
            EmptyView()
        }
    }
}

// MARK: - Keys

struct KeysSettingsView: View {
    @AppStorage("nszKeysPath") private var keysPath = ""

    var body: some View {
        let found = ConvertEngine.switchKeysURL()
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Keys").font(.title2).bold()
                Text("Some systems need keys from your own console. Point MacMan at your files once; they stay where they are.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Switch · prod.keys").fontWeight(.medium)
                        if let found {
                            Text(keysPath.isEmpty ? "Found automatically: \(found.path)" : found.path)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        } else {
                            Text("Not set. Needed to compress Switch games.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Choose…") { Self.chooseSwitchKeys { keysPath = $0.path } }
                    if !keysPath.isEmpty {
                        Button("Forget") { keysPath = "" }
                    }
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Wii U · common.key and title keys").fontWeight(.medium)
                        Text("Only needed to decrypt. Chosen in Advanced tools › Wii U when you need them.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))

            Spacer()
            Label("MacMan never includes, downloads or uploads keys. Only the file's location is remembered.",
                  systemImage: "lock")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
    }

    static func chooseSwitchKeys(_ done: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.prompt = "Use Keys"
        panel.message = "Choose your prod.keys file"
        if panel.runModal() == .OK, let url = panel.url { done(url) }
    }
}

// MARK: - Library

/// Where the DATs live and what's in them.
struct LibrarySettingsView: View {
    @EnvironmentObject private var check: CheckModel
    @AppStorage(DATLibrary.folderKey) private var customFolder = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Library").font(.title2).bold()
                Text("The DATs Check compares your games against. Set this up once; every DAT in the folder is used.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(customFolder.isEmpty ? "MacMan's DAT folder" : URL(fileURLWithPath: customFolder).lastPathComponent)
                            .fontWeight(.medium)
                        Text(DATLibrary.folder.path).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Open") {
                        try? FileManager.default.createDirectory(at: DATLibrary.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(DATLibrary.folder)
                    }
                }
                Divider()
                HStack {
                    statusText
                    Spacer()
                    Button("Read again") { check.loadLibrary() }
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))

            ScrollView { DATListView() }
                .frame(maxHeight: 200)

            HStack {
                Button("Add DAT files…") { addDATs() }
                Button(customFolder.isEmpty ? "Use a folder you already have…" : "Use another folder…") { chooseFolder() }
                if !customFolder.isEmpty {
                    Button("Use MacMan's folder") { customFolder = ""; check.loadLibrary() }
                }
            }

            ESDESyncSettings()

            HStack(spacing: 16) {
                Link("Get Redump DATs", destination: URL(string: "http://redump.org/downloads/")!)
                Link("Get No-Intro DATs", destination: URL(string: "https://datomatic.no-intro.org/index.php?page=download&s=64&op=daily")!)
            }
            .font(.callout)

            Spacer()
            Label("DATs contain no games, only fingerprints. Nothing is uploaded.", systemImage: "lock")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
        .task { if check.library == nil { check.loadLibrary() } }
    }

    @ViewBuilder
    private var statusText: some View {
        switch check.libraryState {
        case .loading(let message):
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text(message).font(.callout) }
        case .empty:
            Text("No DATs yet").font(.callout).foregroundStyle(.secondary)
        case .failed(let why):
            Text(why).font(.callout).foregroundStyle(.red)
        case .ready:
            let lib = check.library
            Text("\(lib?.dats.count ?? 0) DATs · \((lib?.gameCount ?? 0).formatted()) games")
                .font(.callout)
        }
    }

    private func addDATs() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose .dat files, or the No-Intro daily pack (.zip)"
        if panel.runModal() == .OK { check.importDATs(panel.urls) }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Use Folder"
        if panel.runModal() == .OK, let url = panel.url {
            customFolder = url.path
            check.loadLibrary()
        }
    }
}

// MARK: - Automation

/// Watch folders and Open at login. Shortcuts actions need no setup.
struct AutomationSettingsView: View {
    @EnvironmentObject private var watch: WatchFolderService
    @State private var openAtLogin = LoginItem.isEnabled
    @State private var presets: [OrganizePreset] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Automation").font(.title2).bold()
                Text("Folders MacMan watches while it's open. New games that land in them are converted, or organized with a preset.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                if watch.folders.isEmpty {
                    Text("No watch folders yet").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(18)
                }
                ForEach(watch.folders) { folder in
                    HStack(spacing: 12) {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(folder.url.lastPathComponent).fontWeight(.medium)
                            Text(folder.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Picker("", selection: Binding(get: { folder.action }, set: { watch.setAction($0, for: folder.id) })) {
                            Text("Convert in place").tag(WatchFolder.Action.convert)
                            ForEach(presets) { p in
                                Text("Organize with “\(p.name)”").tag(WatchFolder.Action.organize(preset: p.name))
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                        Button { watch.remove(folder.id) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    if folder.id != watch.folders.last?.id { Divider() }
                }
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))

            HStack {
                Button("Add watch folder…") { addFolder() }
                Spacer()
                if let event = watch.lastEvent {
                    Text(event).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }

            Toggle("Open MacMan at login, so watch folders keep working", isOn: $openAtLogin)
                .onChange(of: openAtLogin) { _, on in LoginItem.set(on) }

            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Shortcuts").fontWeight(.medium)
                Text("MacMan adds Convert Games, Check Games and Organize Games actions to the Shortcuts app. Organize uses your presets.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(24)
        .onAppear { presets = PresetStore.all() }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Watch"
        if panel.runModal() == .OK, let url = panel.url { watch.add(url, action: .convert) }
    }
}

// MARK: - DAT list

/// Every DAT in the library: name, version, games, file. Used in Settings and Check.
struct DATListView: View {
    @EnvironmentObject private var check: CheckModel
    @State private var confirmRemove: DATLibrary.DAT?

    var body: some View {
        let dats = (check.library?.dats ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        VStack(spacing: 0) {
            if dats.isEmpty {
                Text("No DATs yet").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(18)
            }
            ForEach(dats) { dat in
                HStack(spacing: 12) {
                    Image(systemName: "doc.text").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(dat.name).fontWeight(.medium).lineLimit(1)
                        Text(detail(dat)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button { NSWorkspace.shared.activateFileViewerSelecting([dat.url]) } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .buttonStyle(.borderless).help("Show in Finder")
                    Button { confirmRemove = dat } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help("Remove this DAT")
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                if dat.id != dats.last?.id { Divider() }
            }
        }
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .confirmationDialog("Remove \(confirmRemove?.name ?? "this DAT")?", isPresented: Binding(
            get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let dat = confirmRemove { check.removeDAT(dat) }
                confirmRemove = nil
            }
        } message: {
            Text("The DAT file goes to the Trash. Your games aren't touched.")
        }
    }

    private func detail(_ dat: DATLibrary.DAT) -> String {
        var parts: [String] = []
        if !dat.versionLabel.isEmpty { parts.append(dat.versionLabel) }
        parts.append("\(dat.games.formatted()) games")
        parts.append(dat.url.lastPathComponent)
        return parts.joined(separator: " · ")
    }
}

// MARK: - ES-DE sync

/// Where ES-DE keeps artwork and game lists, so renames keep them in step.
struct ESDESyncSettings: View {
    @AppStorage(FrontendSync.Key.enabled) private var enabled = true
    @AppStorage(FrontendSync.Key.mediaFolder) private var mediaPath = ""
    @AppStorage(FrontendSync.Key.gamelistFolder) private var gamelistPath = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("When renaming games, also update playlists and ES-DE artwork", isOn: $enabled)
            if enabled {
                folderRow("Artwork (downloaded_media)", path: $mediaPath, found: FrontendSync.mediaFolder)
                folderRow("Game lists (gamelists)", path: $gamelistPath, found: FrontendSync.gamelistFolder)
            }
        }
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private func folderRow(_ title: String, path: Binding<String>, found: URL?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout)
                Text(found?.path ?? "Not found. Choose the folder if you use ES-DE.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.prompt = "Use Folder"
                if panel.runModal() == .OK, let url = panel.url { path.wrappedValue = url.path }
            }
            if !path.wrappedValue.isEmpty {
                Button("Reset") { path.wrappedValue = "" }
            }
        }
    }
}
