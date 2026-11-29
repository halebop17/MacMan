import AppKit
import CoreSpotlight
import Foundation
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Spotlight

/// Adds converted, organized and verified games to Spotlight with what MacMan
/// knows about them (system, format), so a search for "PlayStation 2" finds them.
enum SpotlightIndex {
    static let domain = "com.macman.games"

    static func index(_ entries: [(url: URL, title: String, detail: String)]) {
        guard !entries.isEmpty, Bundle.main.bundleIdentifier != nil else { return }
        let items = entries.map { entry -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: .data)
            attributes.title = entry.title
            attributes.displayName = entry.title
            attributes.contentDescription = entry.detail
            attributes.contentURL = entry.url
            attributes.keywords = entry.detail.components(separatedBy: " · ") + ["game", "MacMan"]
            return CSSearchableItem(uniqueIdentifier: entry.url.path, domainIdentifier: domain, attributeSet: attributes)
        }
        CSSearchableIndex.default().indexSearchableItems(items, completionHandler: nil)
    }
}

// MARK: - Watch folders

/// A folder MacMan watches while it's open. New games that land in it are
/// converted in place, or organized with a preset.
struct WatchFolder: Codable, Identifiable, Hashable {
    enum Action: Codable, Hashable {
        case convert
        case organize(preset: String)
    }

    var id = UUID()
    var path: String
    var action: Action

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

@MainActor
final class WatchFolderService: ObservableObject {
    @Published private(set) var folders: [WatchFolder] = []
    @Published private(set) var lastEvent: String?

    private let key = "automation.watchFolders"
    private var sources: [UUID: DispatchSourceFileSystemObject] = [:]
    private var known: [UUID: Set<String>] = [:]
    private var pending: [UUID: Task<Void, Never>] = [:]

    weak var engine: ConvertEngine?
    weak var organize: OrganizeEngine?

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([WatchFolder].self, from: data) {
            folders = saved
        }
    }

    func startAll() {
        folders.forEach(start)
    }

    func add(_ url: URL, action: WatchFolder.Action) {
        let folder = WatchFolder(path: url.path, action: action)
        folders.append(folder)
        save()
        start(folder)
    }

    func remove(_ id: UUID) {
        sources[id]?.cancel()
        sources[id] = nil
        known[id] = nil
        folders.removeAll { $0.id == id }
        save()
    }

    func setAction(_ action: WatchFolder.Action, for id: UUID) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].action = action
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(folders) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// Watches the folder itself; files already in it when watching starts are left alone.
    private func start(_ folder: WatchFolder) {
        guard sources[folder.id] == nil else { return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        known[folder.id] = Set(Self.files(in: folder.url))
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .extend],
                                                               queue: .main)
        let id = folder.id
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.changed(id) }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        sources[folder.id] = source
    }

    /// Waits until new files stop growing (a copy or download has finished), then acts.
    private func changed(_ id: UUID) {
        pending[id]?.cancel()
        pending[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled, let folder = self.folders.first(where: { $0.id == id }) else { return }
            var sizes = Self.sizes(Self.newFiles(in: folder, known: self.known[id] ?? []))
            while !sizes.isEmpty && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                let again = Self.sizes(Array(sizes.keys))
                if again == sizes { break }
                sizes = again
            }
            guard !Task.isCancelled else { return }
            let fresh = Array(sizes.keys)
            guard !fresh.isEmpty else { return }
            self.known[id, default: []].formUnion(fresh.map(\.path))
            await self.act(folder, files: fresh)
        }
    }

    private func act(_ folder: WatchFolder, files: [URL]) async {
        let names = files.count == 1 ? files[0].lastPathComponent : "\(files.count) new files"
        switch folder.action {
        case .convert:
            engine?.convertAutomatically(files)
            lastEvent = "Converting \(names) from \(folder.url.lastPathComponent)"
        case .organize(let presetName):
            guard let preset = PresetStore.preset(named: presetName) else {
                lastEvent = "Preset “\(presetName)” no longer exists"
                return
            }
            let started = await organize?.runAutomatically(files, preset: preset) ?? false
            lastEvent = started ? "Organizing \(names) with “\(presetName)”" : "Organize was busy; \(names) skipped"
        }
    }

    nonisolated private static func files(in folder: URL) -> [String] {
        GameDetector.expand([folder]).map(\.path)
    }

    nonisolated private static func newFiles(in folder: WatchFolder, known: Set<String>) -> [URL] {
        GameDetector.expand([folder.url]).filter { !known.contains($0.path) && !$0.lastPathComponent.hasPrefix(".") }
    }

    nonisolated private static func sizes(_ urls: [URL]) -> [URL: Int64] {
        Dictionary(uniqueKeysWithValues: urls.map { ($0, GameDetector.fileSize($0)) })
    }
}

// MARK: - Open at login

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) {
        if enabled { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
    }
}
