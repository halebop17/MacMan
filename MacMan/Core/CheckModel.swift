import AppKit
import Foundation

/// State for the Check screen: the DAT library and the latest results.
/// Lives for the whole app session so results survive switching screens.
@MainActor
final class CheckModel: ObservableObject {
    enum LibraryState: Equatable {
        case loading(String)
        case empty
        case ready
        case failed(String)
    }

    @Published private(set) var libraryState: LibraryState = .loading("Reading your DATs…")
    @Published private(set) var library: DATLibrary?
    @Published private(set) var results: [LibraryResult] = []
    @Published private(set) var missing: [LibraryChecker.Missing] = []
    @Published private(set) var isChecking = false
    @Published private(set) var checked = 0
    @Published private(set) var total = 0
    @Published var message: String?
    /// What else "Fix names" updated (playlists, ES-DE artwork, game lists).
    @Published var fixSummary: String?

    let detector: ToolDetector
    private var task: Task<Void, Never>?
    /// Files handed over (from Finder) before the library finished loading.
    private var pending: [URL]?

    init(detector: ToolDetector) {
        self.detector = detector
    }

    // MARK: Library

    func loadLibrary() {
        libraryState = .loading("Reading your DATs…")
        Task {
            do {
                let lib = try await Task.detached(priority: .userInitiated) {
                    try DATLibrary.load { _ in }
                }.value
                library = lib
                libraryState = lib.dats.isEmpty ? .empty : .ready
                if let urls = pending, !lib.dats.isEmpty {
                    pending = nil
                    check(urls)
                }
            } catch {
                libraryState = .failed(error.localizedDescription)
            }
        }
    }

    /// Moves a DAT to the Trash and reloads the library.
    func removeDAT(_ dat: DATLibrary.DAT) {
        try? FileManager.default.trashItem(at: dat.url, resultingItemURL: nil)
        loadLibrary()
    }

    func importDATs(_ urls: [URL]) {
        libraryState = .loading("Adding DATs…")
        Task {
            do {
                try await DATLibrary.importFiles(urls)
            } catch {
                message = "Couldn't add those files: \(error.localizedDescription)"
            }
            loadLibrary()
        }
    }

    // MARK: Checking

    func check(_ urls: [URL]) {
        guard let library, !isChecking else { return }
        let tools = HashingTools(
            chdman: detector.tool(id: "chdman")?.executableURL,
            dolphinTool: detector.tool(id: "dolphin-tool")?.executableURL,
            maxcso: detector.tool(id: "maxcso")?.executableURL
        )
        results = []
        missing = []
        isChecking = true
        checked = 0

        task = Task {
            let items = await Task.detached { CheckItem.items(from: urls) }.value
            total = items.count
            var collected: [LibraryResult] = []
            for item in items {
                if Task.isCancelled { break }
                let result = await Task.detached(priority: .userInitiated) { () -> LibraryResult in
                    do {
                        let pieces = try await ContainerHasher.pieces(for: item, tools: tools)
                        return LibraryChecker.evaluate(item, pieces: pieces, library: library)
                    } catch {
                        return LibraryResult(item: item, kind: .notChecked,
                                             detail: "Couldn't read this file: \(ContainerHasher.describe(error))")
                    }
                }.value
                collected.append(result)
                results = collected
                checked += 1
            }
            LibraryChecker.markDuplicates(&collected)
            results = collected
            missing = LibraryChecker.missing(results: collected, library: library)
            HashCache.shared.save()
            SpotlightIndex.index(collected.filter { $0.kind == .verified }.map {
                ($0.item.primaryURL, $0.matchedGame ?? $0.item.name, "Verified · \($0.detail)")
            })
            isChecking = false
        }
    }

    /// Checks the files as soon as the DAT library is loaded.
    func checkWhenReady(_ urls: [URL]) {
        if library != nil, libraryState == .ready {
            check(urls)
        } else {
            pending = urls
            if library == nil { loadLibrary() }
        }
    }

    func stop() { task?.cancel() }

    func clear() {
        guard !isChecking else { return }
        fixSummary = nil
        results = []
        missing = []
    }

    // MARK: Fixing names

    var renamable: [LibraryResult] { results.filter { $0.kind == .wrongName && !$0.renames.isEmpty } }

    func fixNames(_ only: LibraryResult? = nil) {
        var failures: [String] = []
        var done: [(from: URL, to: URL)] = []
        let targets = only.map { [$0] } ?? renamable
        for target in targets {
            guard let i = results.firstIndex(where: { $0.id == target.id }) else { continue }
            do {
                _ = try LibraryChecker.applyRenames(results[i])
                done += results[i].renames.map { ($0.from, $0.to) }
                results[i].kind = .verified
                results[i].detail = "Renamed to \(results[i].matchedGame ?? "its official name")"
                results[i].renames = []
            } catch {
                failures.append("\(target.item.primaryURL.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            message = "Some files weren't renamed because the name is already taken:\n" + failures.joined(separator: "\n")
        }
        let synced = FrontendSync.apply(done)
        let gameCount = targets.count - failures.count
        fixSummary = gameCount > 0
            ? "Renamed \(gameCount) \(gameCount == 1 ? "game" : "games"). " + (synced.text ?? "")
            : nil
    }

    func exportFixdat(_ m: LibraryChecker.Missing) {
        guard let library else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "fixDat_\(m.datName).dat"
        if panel.runModal() == .OK, let url = panel.url {
            try? LibraryChecker.fixdat(m, library: library).write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

extension ContainerHasher {
    static func describe(_ error: Error) -> String {
        if case ToolRunnerError.processFailed(_, let stderr) = error {
            return stderr.split(separator: "\n").last.map(String.init) ?? "the tool stopped with an error"
        }
        return error.localizedDescription
    }
}
