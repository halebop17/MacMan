import AppKit
import Foundation

/// One row in the Convert list.
struct ConvertItem: Identifiable {
    let id = UUID()
    var game: DetectedGame
    let options: [TargetFormat]
    var target: TargetFormat?
    var status: Status = .ready
    var outputURL: URL?
    var outputBytes: Int64?
    var originalsTrashed = false
    /// Found when the game was added, e.g. "encrypted"; the row can't convert.
    var fileProblem: String?

    enum Status: Equatable {
        /// In the list, not started.
        case ready
        /// Queued in a running batch.
        case waiting
        case working(String)
        case verifying
        case verified
        case skipped(String)
        case failed(String)
        case cancelled
    }

    var estimatedBytes: Int64? {
        guard let target else { return nil }
        return Int64(Double(game.totalBytes) * FormatCatalog.estimatedRatio(target, game: game))
    }

    var isFinished: Bool {
        switch status {
        case .verified, .skipped, .failed, .cancelled: return true
        default: return false
        }
    }
}

/// Why a row can't be converted right now, and what would fix it.
enum Blocker {
    case notConvertible(String)
    case missingTool(ManagedTool)
    case needsJava
    case needsKeys
    case needsAppleSilicon
}

enum ConvertError: LocalizedError {
    case notEnoughSpace(needed: Int64, volume: String)
    case notVerified
    case noOutput

    var errorDescription: String? {
        switch self {
        case .notEnoughSpace(let needed, let volume):
            return "Not enough free space on \(volume). Needs about \(Bytes.string(needed))."
        case .notVerified:
            return "Couldn't verify the new file. Original kept."
        case .noOutput:
            return "The tool finished without writing a file. Original kept."
        }
    }
}

/// Runs every conversion started from the Convert screen.
///
/// Each game goes through the same safe path: free-space check → write into a
/// hidden temp folder → verify → move into place → only then move the originals
/// to the Trash (if that option is on). Cancel or a crash never leaves a
/// half-written file where the output should be.
@MainActor
final class ConvertEngine: ObservableObject {
    enum Phase: Equatable {
        case empty
        case scanning(String)
        case ready
        case running
        case done
    }

    @Published private(set) var items: [ConvertItem] = []
    @Published private(set) var phase: Phase = .empty
    @Published private(set) var progress: [UUID: Double] = [:]
    @Published private(set) var currentID: UUID?
    @Published var isPaused = false
    @Published private(set) var lastReport: RunReport?

    let detector: ToolDetector
    private var runTask: Task<Void, Never>?
    /// Start converting as soon as the current scan finishes (watch folders, Shortcuts).
    private var autoStart = false
    /// Files that arrived while a batch was running; converted next.
    private var pendingAutomatic: [URL] = []
    private var logs: [UUID: LogBuffer] = [:]

    init(detector: ToolDetector) {
        self.detector = detector
    }

    // MARK: Adding and removing games

    func add(_ urls: [URL]) {
        guard phase != .running else { return }
        let existing = Set(items.map { $0.game.primaryURL.standardizedFileURL })
        phase = .scanning("Looking at your files…")

        Task {
            let files = await Task.detached { GameDetector.expand(urls) }.value
            let archives = files.filter { GameDetector.archiveExtensions.contains($0.pathExtension.lowercased()) }
            let plain = files.filter { !GameDetector.archiveExtensions.contains($0.pathExtension.lowercased()) }

            var games = await Task.detached { GameDetector.scan(plain) }.value
            for archive in archives {
                phase = .scanning("Unpacking \(archive.lastPathComponent)…")
                guard let dir = try? await ArchiveExtractor.extract(archive) else { continue }
                var found = await Task.detached { GameDetector.scan([dir]) }.value
                for i in found.indices { found[i].sourceArchive = archive }
                games += found
            }

            let newItems = games
                .filter { !existing.contains($0.primaryURL.standardizedFileURL) }
                .map { game in
                    ConvertItem(game: game, options: FormatCatalog.options(for: game),
                                target: FormatCatalog.preferredTarget(for: game),
                                fileProblem: FormatCatalog.fileProblem(game))
                }
            items += newItems
            phase = items.isEmpty ? .empty : .ready
            if autoStart {
                autoStart = false
                start()
            }
        }
    }

    /// Adds files and converts them without waiting for a click. If a batch is
    /// running, they're converted when it finishes.
    func convertAutomatically(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        switch phase {
        case .running, .scanning:
            pendingAutomatic += urls
        case .done:
            clear()
            autoStart = true
            add(urls)
        default:
            autoStart = true
            add(urls)
        }
    }

    func remove(_ id: UUID) {
        guard phase == .ready else { return }
        items.removeAll { $0.id == id }
        if items.isEmpty { clear() }
    }

    func clear() {
        guard phase != .running else { return }
        items = []
        progress = [:]
        logs = [:]
        lastReport = nil
        phase = .empty
        ArchiveExtractor.removeAllStaging()
    }

    /// Changes one row's format. nil means "keep as it is".
    ///
    /// A compression pick is remembered for that system and applied to the other
    /// rows of the same system. Unpacking is a deliberate one-off and only
    /// changes this row.
    func setTarget(_ target: TargetFormat?, for id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let game = items[idx].game
        items[idx].target = target
        guard let target, !FormatCatalog.keepsByDefault(game) else { return }
        FormatCatalog.remember(target, for: game)
        for i in items.indices where items[i].game.system == game.system && items[i].options.contains(target)
            && items[i].status == .ready && !FormatCatalog.keepsByDefault(items[i].game) {
            items[i].target = target
        }
    }

    func log(for id: UUID) -> LogBuffer? { logs[id] }

    // MARK: Readiness

    func blocker(for item: ConvertItem) -> Blocker? {
        if let problem = item.fileProblem { return .notConvertible(problem) }
        guard let target = item.target else {
            if FormatCatalog.keepsByDefault(item.game) && !item.options.isEmpty {
                return .notConvertible("Already in the best format")
            }
            return .notConvertible(FormatCatalog.reasonNotConvertible(item.game))
        }
        switch target {
        case .nsz, .xcz, .nsp, .xci:
            if !NszTool.isAppleSilicon { return .needsAppleSilicon }
            if Self.switchKeysURL() == nil { return .needsKeys }
        case .wux, .wud:
            if WiiUTool.findJava() == nil { return .needsJava }
        default:
            break
        }
        let toolID = FormatCatalog.toolID(target, from: item.game)
        if let tool = detector.tool(id: toolID), !tool.isAvailable { return .missingTool(tool) }
        return nil
    }

    var convertibleItems: [ConvertItem] {
        items.filter { $0.status == .ready && blocker(for: $0) == nil }
    }

    var estimatedSaving: Int64 {
        convertibleItems.reduce(0) { $0 + max(0, $1.game.totalBytes - ($1.estimatedBytes ?? $1.game.totalBytes)) }
    }

    static func switchKeysURL() -> URL? {
        let stored = UserDefaults.standard.string(forKey: "nszKeysPath") ?? ""
        if !stored.isEmpty, FileManager.default.fileExists(atPath: stored) { return URL(fileURLWithPath: stored) }
        return NszTool.discoveredKeysFile()
    }

    // MARK: Running

    /// Games in the current (or last) batch.
    var batchItems: [ConvertItem] { items.filter { $0.status != .ready } }
    var batchDoneCount: Int { batchItems.filter(\.isFinished).count }

    func start() {
        guard phase == .ready else { return }
        let runnable = Set(convertibleItems.map(\.id))
        guard !runnable.isEmpty else { return }
        for i in items.indices where runnable.contains(items[i].id) {
            items[i].status = .waiting
        }
        isPaused = false
        phase = .running
        let settings = ConvertSettings.load()
        runTask = Task { await runBatch(settings: settings) }
    }

    /// Stops the current game (its partial output is discarded) and everything after it.
    func stop() {
        runTask?.cancel()
    }

    private func runBatch(settings: ConvertSettings) async {
        SystemFeedback.beginLongTask(reason: "Converting games")
        let job = GameJob(detector: detector)
        var report = RunReport()
        let queue = items.filter { $0.status == .waiting }.map(\.id)

        for (n, id) in queue.enumerated() {
            while isPaused && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            if Task.isCancelled { break }
            SystemFeedback.setDockProgress(Double(n) / Double(queue.count), remaining: queue.count - n)
            await process(id, settings: settings, job: job)
            if let item = items.first(where: { $0.id == id }) { report.entries.append(entry(for: item)) }
        }

        for i in items.indices {
            switch items[i].status {
            case .waiting, .working, .verifying: items[i].status = .cancelled
            default: break
            }
        }
        currentID = nil

        if settings.trashOriginals { trashFinishedArchives() }
        writePlaylists()

        report.save()
        lastReport = report
        SystemFeedback.setDockProgress(nil, remaining: 0)
        SystemFeedback.endLongTask()
        ArchiveExtractor.removeAllStaging()
        phase = .done

        SpotlightIndex.index(items.filter { $0.status == .verified }.compactMap { item in
            item.outputURL.map { ($0, item.game.name, "\(item.game.system.displayName) · \(item.target?.label ?? "")") }
        })

        if !pendingAutomatic.isEmpty {
            let next = pendingAutomatic
            pendingAutomatic = []
            convertAutomatically(next)
        }

        let done = items.filter { $0.status == .verified }.count
        let failed = items.filter { if case .failed = $0.status { return true } else { return false } }.count
        var body = "\(done) converted · saved \(Bytes.string(report.bytesSaved))"
        if failed > 0 { body += " · \(failed) need a look" }
        if !NSApp.isActive { SystemFeedback.notify(title: "MacMan is done", body: body) }
    }

    private func process(_ id: UUID, settings: ConvertSettings, job: GameJob) async {
        guard let idx = items.firstIndex(where: { $0.id == id }), let target = items[idx].target else { return }
        let game = items[idx].game
        currentID = id
        let log = LogBuffer()
        logs[id] = log
        let fm = FileManager.default

        let original = game.sourceArchive ?? game.primaryURL
        let destDir = settings.outputFolder ?? original.deletingLastPathComponent()
        var output = destDir.appendingPathComponent(game.name)
            .appendingPathExtension(FormatCatalog.outputExtension(target, for: game))

        // 1. Existing output: follow the conflict policy.
        if fm.fileExists(atPath: output.path) {
            switch settings.conflict {
            case .skip:
                setStatus(id, .skipped("A converted file is already there"))
                return
            case .rename:
                output = SafeOutput.uniqueURL(for: output)
            case .overwrite:
                break
            case .overwriteIfBroken:
                setStatus(id, .working("Checking the file that's already there"))
                if (try? await job.verify(output, target: target, game: game, log: log)) != nil {
                    setStatus(id, .skipped("Already converted, and it checks out"))
                    return
                }
            }
        }

        // 2. Free space: the input size plus a 256 MB margin (more for ISO output).
        let ratio = max(1.0, FormatCatalog.estimatedRatio(target, game: game))
        let needed = Int64(Double(game.totalBytes) * ratio) + 256 * 1024 * 1024
        if let values = try? destDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeNameKey]),
           let free = values.volumeAvailableCapacityForImportantUsage, free < needed {
            setStatus(id, .failed(ConvertError.notEnoughSpace(needed: needed, volume: values.volumeName ?? "this disk").localizedDescription))
            return
        }

        // 3–5. Convert in a temp folder, verify, move into place.
        let relay = ProgressRelay { [weak self] value in self?.progress[id] = value }
        progress[id] = nil
        let outputBytes: Int64
        do {
            outputBytes = try await job.produce(game, to: target, output: output, compression: settings.compression,
                                                log: log, relay: relay) { [weak self] phase in
                Task { @MainActor in
                    self?.progress[id] = nil
                    self?.setStatus(id, phase == "Verifying" ? .verifying : .working(phase))
                }
            }
        } catch {
            if Task.isCancelled || error is CancellationError { setStatus(id, .cancelled) }
            else { setStatus(id, .failed(Self.describe(error))) }
            return
        }

        // 6. Originals to the Trash, only now that the new file is verified and saved.
        var trashed = false
        if settings.trashOriginals && game.sourceArchive == nil {
            trashed = true
            for member in game.memberURLs where member.standardizedFileURL != output.standardizedFileURL {
                if (try? fm.trashItem(at: member, resultingItemURL: nil)) == nil { trashed = false }
            }
        }

        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].outputURL = output
        items[i].outputBytes = outputBytes
        items[i].originalsTrashed = trashed
        items[i].status = .verified
        progress[id] = nil
    }

    // MARK: After the batch

    /// An archive goes to the Trash only when every game unpacked from it converted.
    private func trashFinishedArchives() {
        let byArchive = Dictionary(grouping: items.filter { $0.game.sourceArchive != nil }) { $0.game.sourceArchive! }
        for (archive, games) in byArchive where games.allSatisfy({ $0.status == .verified }) {
            if (try? FileManager.default.trashItem(at: archive, resultingItemURL: nil)) != nil {
                for i in items.indices where items[i].game.sourceArchive == archive {
                    items[i].originalsTrashed = true
                }
            }
        }
    }

    /// Multi-disc games get an .m3u next to their discs so emulators show one entry.
    private func writePlaylists() {
        let discs = items.filter { $0.status == .verified && $0.game.system.usesPlaylists && $0.game.discNumber != nil }
        let groups = Dictionary(grouping: discs) { item -> String in
            "\(item.outputURL?.deletingLastPathComponent().path ?? "")|\(item.game.discGroup ?? "")"
        }
        for (_, group) in groups where group.count > 1 {
            let sorted = group.sorted { ($0.game.discNumber ?? 0) < ($1.game.discNumber ?? 0) }
            guard let dir = sorted.first?.outputURL?.deletingLastPathComponent(),
                  let name = sorted.first?.game.discGroup, !name.isEmpty else { continue }
            let list = sorted.compactMap { $0.outputURL?.lastPathComponent }.joined(separator: "\n") + "\n"
            try? list.write(to: dir.appendingPathComponent(name).appendingPathExtension("m3u"), atomically: true, encoding: .utf8)
        }
    }

    // MARK: Helpers

    private func setStatus(_ id: UUID, _ status: ConvertItem.Status) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].status = status
    }

    private func entry(for item: ConvertItem) -> RunReport.Entry {
        let result: String
        switch item.status {
        case .verified: result = item.originalsTrashed ? "Verified, original moved to Trash" : "Verified"
        case .skipped(let why): result = "Skipped: \(why)"
        case .failed(let why): result = "Failed: \(why)"
        case .cancelled: result = "Cancelled"
        default: result = "Not run"
        }
        return RunReport.Entry(
            game: item.game.name, system: item.game.system.displayName, from: item.game.format.label,
            to: item.target?.label, inputBytes: item.game.totalBytes,
            outputBytes: item.status == .verified ? item.outputBytes : nil,
            result: result, output: item.outputURL?.path
        )
    }

    static func describe(_ error: Error) -> String {
        if case ToolRunnerError.processFailed(_, let stderr) = error {
            let last = stderr.split(separator: "\n").last.map(String.init) ?? ""
            return last.isEmpty ? "The conversion tool stopped with an error. Original kept." : "\(last) Original kept."
        }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
