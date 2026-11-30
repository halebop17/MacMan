import SwiftUI

/// Organize: point MacMan at a messy folder, get a clean library.
/// A four-step wizard: Folder → Where to → Review → Go.
struct OrganizeView: View {
    @EnvironmentObject private var organize: OrganizeEngine
    @State private var isTargeted = false
    @State private var showCustomise = false
    @State private var showSavePreset = false
    @State private var presetName = ""
    @State private var showSkipped = false
    @State private var drives: [DestinationDrive] = []
    @State private var presets: [OrganizePreset] = []

    var body: some View {
        VStack(spacing: 0) {
            switch organize.step {
            case .folder: folderStep
            case .destination: destinationStep
            case .review: reviewStep
            case .running, .done: runStep
            }
            Divider()
            footer
        }
        .navigationTitle("Organize")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { stepIndicator }
        }
        .sheet(isPresented: $showCustomise) { CustomiseSheet() }
        .alert("Save as preset", isPresented: $showSavePreset) {
            TextField("Name", text: $presetName)
            Button("Save") { savePreset() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves these choices and destination so you can reuse them, also from watch folders and Shortcuts.")
        }
        .onAppear {
            drives = DestinationDrive.removable()
            presets = PresetStore.all()
        }
    }

    // MARK: Steps indicator

    private var stepIndicator: some View {
        HStack(spacing: 8) {
            stepChip(1, "Folder", .folder)
            line
            stepChip(2, "Where to", .destination)
            line
            stepChip(3, "Review", .review)
            line
            stepChip(4, "Go", .running)
        }
        .padding(.horizontal, 8)
    }

    private var line: some View { Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 24, height: 1) }

    private func stepChip(_ n: Int, _ title: String, _ step: OrganizeEngine.Step) -> some View {
        let current = organize.step == step || (step == .running && organize.step == .done)
        let done = organize.step > step && !(step == .running)
        return HStack(spacing: 6) {
            ZStack {
                Circle().fill(current ? Color.accentColor : done ? Color.green.opacity(0.25) : Color.primary.opacity(0.08))
                    .frame(width: 20, height: 20)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.green)
                } else {
                    Text("\(n)").font(.system(size: 10, weight: .semibold)).foregroundStyle(current ? .white : .secondary)
                }
            }
            Text(title).font(.callout).fontWeight(current ? .medium : .regular).foregroundStyle(current ? .primary : .secondary)
        }
    }

    // MARK: 1. Folder

    private var folderStep: some View {
        Group {
            if organize.sources.isEmpty {
                VStack(spacing: 0) {
                    Spacer(minLength: 24)
                    Button(action: chooseSources) {
                        VStack(spacing: 14) {
                            Image(systemName: "folder.badge.gearshape").font(.system(size: 36))
                                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                            Text("Drop the folder with your games").font(.title2).fontWeight(.semibold)
                            Text("However messy. MacMan sorts it into a clean library somewhere else; your files stay as they are.")
                                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Text("or choose a folder…").foregroundStyle(Color.accentColor)
                        }
                        .padding(32)
                        .frame(maxWidth: 620).frame(height: 340)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(isTargeted ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.02)))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(isTargeted ? Color.accentColor : Color.primary.opacity(0.15),
                                          style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(32)
                    Spacer(minLength: 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let message = organize.scanning {
                            HStack(spacing: 10) { ProgressView().controlSize(.small); Text(message).foregroundStyle(.secondary) }
                        } else {
                            Text("\(organize.games.count) games found").font(.title).bold()
                        }
                        ForEach(organize.sources, id: \.self) { url in
                            Label(url.path, systemImage: "folder").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        if organize.scanning == nil {
                            let byPlatform = Dictionary(grouping: organize.games, by: { Platform.of($0) })
                                .sorted { $0.key.displayName < $1.key.displayName }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
                                ForEach(byPlatform, id: \.key) { platform, games in
                                    HStack {
                                        Text(platform.displayName).fontWeight(.medium)
                                        Spacer()
                                        Text("\(games.count)").foregroundStyle(.secondary)
                                    }
                                    .padding(12)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                            Button("Choose a different folder…") { chooseSources() }.buttonStyle(.link)
                        }
                    }
                    .padding(28)
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            Task {
                var urls: [URL] = []
                for p in providers { if let u = await DropZoneView.loadFileURL(from: p) { urls.append(u) } }
                if !urls.isEmpty { organize.setSources(urls) }
            }
            return true
        }
    }

    // MARK: 2. Destination

    private var destinationStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Where should the library go?").font(.title2).bold()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10)], spacing: 10) {
                        ForEach(drives) { drive in
                            destinationCard(icon: drive.isRemovable ? "sdcard" : "externaldrive", title: drive.name,
                                            detail: "\(Bytes.string(drive.freeBytes)) free\(drive.isFAT32 ? " · FAT32" : "")",
                                            selected: organize.destination == drive.id) {
                                organize.destination = drive.id
                            }
                        }
                        destinationCard(icon: "folder", title: customDestinationTitle,
                                        detail: customDestinationDetail, selected: isCustomDestination) {
                            chooseDestination()
                        }
                    }
                    if organize.destinationIsFAT32 {
                        Label("This drive uses FAT32: files over 4 GB can't be stored. Wii games are split automatically; anything else that big is left out.",
                              systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.orange)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Set up for").font(.title2).bold()
                        Spacer()
                        presetMenu
                    }
                    VStack(spacing: 0) {
                        ForEach(OrganizeLayout.allCases) { layout in
                            Button { organize.options.layout = layout } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: organize.options.layout == layout ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(organize.options.layout == layout ? Color.accentColor : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(layout.title).fontWeight(.medium)
                                        Text(layout.detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if layout.isRealHardware {
                                        Text("Real console").font(.caption).foregroundStyle(.secondary)
                                            .padding(.horizontal, 8).padding(.vertical, 3)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                }
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if layout != OrganizeLayout.allCases.last { Divider().padding(.leading, 42) }
                        }
                    }
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(28)
        }
    }

    private var isCustomDestination: Bool {
        guard let d = organize.destination else { return false }
        return !drives.contains { $0.id == d }
    }
    private var customDestinationTitle: String {
        isCustomDestination ? (organize.destination?.lastPathComponent ?? "A folder") : "A folder on this Mac"
    }
    private var customDestinationDetail: String {
        isCustomDestination ? "\(Bytes.string(DestinationDrive.freeSpace(organize.destination!.existingAncestor))) free · Change…" : "Choose…"
    }

    private func destinationCard(icon: String, title: String, detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2).foregroundStyle(selected ? Color.accentColor : .secondary).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(14)
            .background(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var presetMenu: some View {
        Menu("Presets") {
            if presets.isEmpty {
                Text("No presets yet")
            }
            ForEach(presets) { preset in
                Button(preset.name) {
                    organize.options = preset.options
                    if let path = preset.destinationPath { organize.destination = URL(fileURLWithPath: path) }
                }
            }
            Divider()
            Button("Save current choices as a preset…") { presetName = ""; showSavePreset = true }
            if !presets.isEmpty {
                Menu("Delete") {
                    ForEach(presets) { p in Button(p.name, role: .destructive) { PresetStore.delete(p.name); presets = PresetStore.all() } }
                }
            }
        }
        .fixedSize()
    }

    // MARK: 3. Review

    private var reviewStep: some View {
        let planned = organize.planned
        let skipped = organize.items.filter { if case .skip = $0.action { return true } else { return false } }
        let byPlatform = Dictionary(grouping: planned, by: \.platform).sorted { $0.key.displayName < $1.key.displayName }
        let free = organize.destination.map { DestinationDrive.freeSpace($0.existingAncestor) } ?? 0
        let enough = free == 0 || free > organize.plannedBytes

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Here's the plan").font(.title).bold()
                    Text("Nothing has been touched yet. Check it over, then press Organize.").foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    summaryCard(icon: "folder", label: "From", value: organize.sources.first?.lastPathComponent ?? "", detail: "\(organize.games.count) games")
                    summaryCard(icon: organize.options.layout.isRealHardware ? "gamecontroller" : "externaldrive",
                                label: "To", value: "\(organize.destination?.lastPathComponent ?? "") · \(organize.options.layout.title)",
                                detail: enough ? "\(Bytes.string(free)) free · needs about \(Bytes.string(organize.plannedBytes))"
                                               : "Not enough space: needs about \(Bytes.string(organize.plannedBytes))",
                                warn: !enough)
                }

                VStack(spacing: 0) {
                    HStack {
                        Text("System").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Games").frame(width: 70, alignment: .trailing)
                        Text("Becomes").frame(width: 170, alignment: .leading).padding(.leading, 20)
                        Text("Size after").frame(width: 100, alignment: .trailing)
                    }
                    .font(.caption).fontWeight(.semibold).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    Divider()
                    ForEach(byPlatform, id: \.key) { platform, items in
                        HStack {
                            Text(platform.displayName).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(items.count)").frame(width: 70, alignment: .trailing)
                            Text(becomes(items)).foregroundStyle(.secondary).frame(width: 170, alignment: .leading).padding(.leading, 20)
                            Text(Bytes.string(items.reduce(0) { $0 + $1.estimatedBytes })).foregroundStyle(.secondary)
                                .frame(width: 100, alignment: .trailing)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        Divider()
                    }
                }
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))

                HStack(spacing: 14) {
                    Text(policyLine).foregroundStyle(.secondary)
                    if !skipped.isEmpty {
                        Text("·").foregroundStyle(.tertiary)
                        Button("\(skipped.count) left out") { showSkipped.toggle() }.buttonStyle(.link)
                    }
                    if planned.contains(where: { $0.game.discNumber != nil && $0.platform.usesPlaylists }) {
                        Text("·").foregroundStyle(.tertiary)
                        Text("Multi-disc games get a playlist").foregroundStyle(.secondary)
                    }
                }
                .font(.callout)

                if showSkipped {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(skipped) { item in
                            HStack {
                                Text(item.game.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if case .skip(let why) = item.action { Text(why).font(.caption).foregroundStyle(.secondary) }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            Divider()
                        }
                    }
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(28)
        }
    }

    private var policyLine: String {
        var parts: [String] = []
        let o = organize.options
        if o.oneGamePerTitle { parts.append("One copy per game, \(o.regionPriority.prefix(2).joined(separator: " first, then "))") }
        if o.skipPrerelease { parts.append("no betas or demos") }
        return parts.isEmpty ? "Every file is kept" : parts.joined(separator: ", ")
    }

    private func becomes(_ items: [OrganizeItem]) -> String {
        var labels: [String] = []
        for item in items {
            let label: String
            switch item.action {
            case .convert(let t): label = t.label
            case .copy: label = "Copied as-is"
            case .skip: continue
            }
            if !labels.contains(label) { labels.append(label) }
        }
        return labels.joined(separator: ", ")
    }

    private func summaryCard(icon: String, label: String, value: String, detail: String, warn: Bool = false) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(warn ? .red : .secondary)
            }
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: 4. Go

    private var runStep: some View {
        let batch = organize.items.filter { $0.status != .ready }
        let done = batch.filter(\.isFinished).count
        let current = organize.currentID.flatMap { organize.progress[$0] } ?? 0
        let fraction = batch.isEmpty ? 0 : (Double(done) + current) / Double(batch.count)
        let failed = batch.filter { if case .failed = $0.status { return true } else { return false } }.count

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                if organize.step == .running {
                    Text("Organizing \(min(done + 1, batch.count)) of \(batch.count)").font(.title).bold()
                    Text("Your originals stay where they are. You can close this window; MacMan keeps going.").foregroundStyle(.secondary)
                    ProgressView(value: fraction)
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: failed == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 34)).foregroundStyle(failed == 0 ? .green : .orange)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(failed == 0 ? "Your library is ready" : "Done. \(failed) need a look").font(.title).bold()
                            Text("\(batch.filter { $0.status == .verified }.count) games in \(organize.destination?.lastPathComponent ?? "")")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28).padding(.vertical, 22)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(batch) { item in
                        HStack {
                            Text(item.platform.displayName).font(.caption).foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
                            Text(item.game.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            statusText(item)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 9)
                        Divider()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func statusText(_ item: OrganizeItem) -> some View {
        switch item.status {
        case .waiting: Text("Waiting").foregroundStyle(.secondary)
        case .working(let what):
            if let p = organize.progress[item.id] { Text("\(what) · \(Int(p * 100))%").foregroundStyle(Color.accentColor) }
            else { Text("\(what)…").foregroundStyle(Color.accentColor) }
        case .verifying: Text("Verifying…").foregroundStyle(Color.accentColor)
        case .verified: Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .skipped(let why): Text(why).font(.caption).foregroundStyle(.secondary)
        case .failed(let why): Text(why).font(.caption).foregroundStyle(.red).lineLimit(1).help(why)
        case .cancelled: Text("Stopped").foregroundStyle(.secondary)
        case .ready: EmptyView()
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            switch organize.step {
            case .folder:
                Label("Your files are never moved or changed. Organize makes copies.", systemImage: "checkmark.shield")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Next") { organize.step = .destination }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(organize.games.isEmpty || organize.scanning != nil)
            case .destination:
                Button("Back") { organize.step = .folder }.controlSize(.large)
                Spacer()
                Button("Next") { organize.goToReview() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(organize.destination == nil)
            case .review:
                Button("Back") { organize.step = .destination }.controlSize(.large)
                Button("Customise…") { showCustomise = true }.buttonStyle(.link)
                Button("Save as preset…") { presetName = ""; showSavePreset = true }.buttonStyle(.link)
                Spacer()
                Text("Originals stay where they are.").font(.callout).foregroundStyle(.secondary)
                let n = organize.planned.count
                Button("Organize \(n) \(n == 1 ? "game" : "games")") { organize.start() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    .disabled(n == 0)
            case .running:
                Label("You'll get a notification when it's done.", systemImage: "bell").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Stop") { organize.stop() }.controlSize(.large)
            case .done:
                Spacer()
                if let dest = organize.destination {
                    Button("Show in Finder") { NSWorkspace.shared.open(dest) }.controlSize(.large)
                }
                if organize.lastReport != nil {
                    Button("Export report…") { exportReport() }.controlSize(.large)
                }
                Button("Organize more") { organize.reset() }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 64)
        .background(.bar)
    }

    // MARK: Actions

    private func chooseSources() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK { organize.setSources(panel.urls) }
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Use This Folder"
        if panel.runModal() == .OK { organize.destination = panel.url }
    }

    private func savePreset() {
        let name = presetName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        PresetStore.save(OrganizePreset(name: name, options: organize.options, destinationPath: organize.destination?.path))
        presets = PresetStore.all()
    }

    private func exportReport() {
        guard let report = organize.lastReport else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "MacMan organize report.csv"
        if panel.runModal() == .OK, let url = panel.url { try? report.csv().write(to: url, atomically: true, encoding: .utf8) }
    }
}

extension OrganizeItem {
    var isFinished: Bool {
        switch status {
        case .verified, .skipped, .failed, .cancelled: return true
        default: return false
        }
    }
}

// MARK: - Customise

private struct CustomiseSheet: View {
    @EnvironmentObject private var organize: OrganizeEngine
    @Environment(\.dismiss) private var dismiss
    private static let allRegions = ["USA", "World", "Europe", "Japan", "UK", "Australia", "Canada", "France", "Germany",
                                     "Spain", "Italy", "Korea", "Asia", "Brazil"]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Which versions") {
                    Toggle("One copy per game", isOn: $organize.options.oneGamePerTitle)
                    Toggle("Leave out betas, demos and prototypes", isOn: $organize.options.skipPrerelease)
                    Toggle("Leave out unlicensed games", isOn: $organize.options.skipUnlicensed)
                }
                Section("Region order (top wins)") {
                    ForEach(Array(organize.options.regionPriority.enumerated()), id: \.element) { index, region in
                        HStack {
                            Text("\(index + 1).  \(region)")
                            Spacer()
                            Button { move(index, -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).disabled(index == 0)
                            Button { move(index, 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless)
                                .disabled(index == organize.options.regionPriority.count - 1)
                            Button { organize.options.regionPriority.remove(at: index) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).disabled(organize.options.regionPriority.count == 1)
                        }
                    }
                    Menu("Add region") {
                        ForEach(Self.allRegions.filter { !organize.options.regionPriority.contains($0) }, id: \.self) { r in
                            Button(r) { organize.options.regionPriority.append(r) }
                        }
                    }
                }
                Section("Files") {
                    Toggle("Convert to the best format", isOn: $organize.options.convert)
                    Picker("Compression", selection: $organize.options.compression) {
                        ForEach(CompressionLevel.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Letter folders (A, B, C …)", isOn: $organize.options.letterFolders)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 480, height: 560)
    }

    private func move(_ index: Int, _ delta: Int) {
        let target = index + delta
        guard organize.options.regionPriority.indices.contains(target) else { return }
        organize.options.regionPriority.swapAt(index, target)
    }
}
