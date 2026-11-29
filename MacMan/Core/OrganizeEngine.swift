import AppKit
import Foundation

/// Runs Organize: scan a messy folder, plan a clean library, then build it.
/// Originals are never changed; every output is written to a temp file first.
@MainActor
final class OrganizeEngine: ObservableObject {
    enum Step: Int, Comparable {
        case folder, destination, review, running, done
        static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }
    }

    @Published var step: Step = .folder
    @Published private(set) var sources: [URL] = []
    @Published private(set) var games: [DetectedGame] = []
    @Published private(set) var scanning: String?
    @Published var destination: URL?
    @Published var options = OrganizeOptions() { didSet { if step == .review { rebuildPlan() } } }
    @Published private(set) var items: [OrganizeItem] = []
    @Published private(set) var progress: [UUID: Double] = [:]
    @Published private(set) var currentID: UUID?
    @Published private(set) var lastReport: RunReport?

    let detector: ToolDetector
    private var task: Task<Void, Never>?

    init(detector: ToolDetector) {
        self.detector = detector
    }

    var destinationIsFAT32: Bool { destination.map(DestinationDrive.isFAT32) ?? false }
    var planned: [OrganizeItem] { items.filter { if case .skip = $0.action { return false } else { return true } } }
    var plannedBytes: Int64 { planned.reduce(0) { $0 + $1.estimatedBytes } }

    // MARK: Step 1: scan

    func setSources(_ urls: [URL]) {
        sources = urls
        games = []
        scanning = "Looking at your files…"
        Task {
            let found = await Task.detached { Self.scan(urls) }.value
            games = found
            scanning = nil
        }
    }

    /// Games plus zipped cartridge ROMs (common in No-Intro sets), which are
    /// copied as they are; frontends read them zipped.
    nonisolated static func scan(_ urls: [URL]) -> [DetectedGame] {
        let files = GameDetector.expand(urls)
        let archives = files.filter { GameDetector.archiveExtensions.contains($0.pathExtension.lowercased()) }
        let others = files.filter { !GameDetector.archiveExtensions.contains($0.pathExtension.lowercased()) }
        var games = GameDetector.scan(others)
        for archive in archives {
            guard let inner = innerCartridgeExtension(archive) else { continue }
            let name = archive.deletingPathExtension().lastPathComponent
            var game = DetectedGame(name: name, system: .cartridge, format: .cartridge, primaryURL: archive,
                                    memberURLs: [archive], totalBytes: GameDetector.fileSize(archive),
                                    discNumber: nil, discGroup: nil)
            game.innerExtension = inner
            games.append(game)
        }
        return games
    }

    /// The extension of the single cartridge ROM inside a zip or 7z, if that's what it holds.
    nonisolated static func innerCartridgeExtension(_ archive: URL) -> String? {
        let process = Process()
        process.executableURL = ArchiveExtractor.bsdtar
        process.arguments = ["-tf", archive.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let entries = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).filter { !$0.hasSuffix("/") }
        let exts = Set(entries.map { URL(fileURLWithPath: $0).pathExtension.lowercased() })
        guard exts.count == 1, let ext = exts.first, GameDetector.cartridgeExtensions.contains(ext) else { return nil }
        return ext
    }

    // MARK: Step 3: plan

    func rebuildPlan() {
        guard let destination else { return }
        items = OrganizePlanner.plan(games: games, destination: destination, options: options, fat32: destinationIsFAT32)
    }

    func goToReview() {
        rebuildPlan()
        step = .review
    }

    // MARK: Step 4: run

    func start() {
        guard step == .review, !planned.isEmpty else { return }
        for i in items.indices {
            if case .skip = items[i].action { continue }
            items[i].status = .waiting
        }
        step = .running
        var job = GameJob(detector: detector)
        job.splitForFAT32 = destinationIsFAT32
        let compression = options.compression
        task = Task { await run(job: job, compression: compression) }
    }

    func stop() { task?.cancel() }

    /// Runs a whole Organize with a preset and no clicks (watch folders, Shortcuts).
    /// Returns false if Organize is busy or the preset has no destination.
    @discardableResult
    func runAutomatically(_ urls: [URL], preset: OrganizePreset) async -> Bool {
        guard step != .running, let path = preset.destinationPath, !urls.isEmpty else { return false }
        reset()
        setSources(urls)
        while scanning != nil { try? await Task.sleep(nanoseconds: 200_000_000) }
        options = preset.options
        destination = URL(fileURLWithPath: path, isDirectory: true)
        goToReview()
        guard !planned.isEmpty else { return true }
        start()
        return true
    }

    func reset() {
        guard step != .running else { return }
        sources = []
        games = []
        items = []
        progress = [:]
        lastReport = nil
        step = .folder
    }

    private func run(job: GameJob, compression: CompressionLevel) async {
        SystemFeedback.beginLongTask(reason: "Organizing games")
        var report = RunReport()
        let queue = items.filter { $0.status == .waiting }.map(\.id)

        for (n, id) in queue.enumerated() {
            if Task.isCancelled { break }
            SystemFeedback.setDockProgress(Double(n) / Double(queue.count), remaining: queue.count - n)
            await process(id, job: job, compression: compression)
            if let item = items.first(where: { $0.id == id }) { report.entries.append(entry(item)) }
        }
        for i in items.indices where items[i].status == .waiting || items[i].status == .verifying {
            items[i].status = .cancelled
        }
        if case .working = items.first(where: { $0.id == currentID })?.status, let i = items.firstIndex(where: { $0.id == currentID }) {
            items[i].status = .cancelled
        }
        currentID = nil
        writePlaylists()
        report.save()
        lastReport = report
        SystemFeedback.setDockProgress(nil, remaining: 0)
        SystemFeedback.endLongTask()
        step = .done
        SpotlightIndex.index(items.filter { $0.status == .verified }.compactMap { item in
            item.destination.map { ($0, item.game.name, item.platform.displayName) }
        })
        let done = items.filter { $0.status == .verified }.count
        if !NSApp.isActive { SystemFeedback.notify(title: "Your library is ready", body: "\(done) games organized") }
    }

    private func process(_ id: UUID, job: GameJob, compression: CompressionLevel) async {
        guard let item = items.first(where: { $0.id == id }), let output = item.destination else { return }
        currentID = id
        let log = LogBuffer()
        let fm = FileManager.default

        // Already there? Keep it if it's complete.
        if fm.fileExists(atPath: output.path) {
            switch item.action {
            case .convert(let target):
                set(id, .working("Checking the file that's already there"))
                if (try? await job.verify(output, target: target, game: item.game, log: log)) != nil {
                    set(id, .skipped("Already there, and it checks out"))
                    return
                }
            case .copy:
                if GameDetector.fileSize(output) == GameDetector.fileSize(item.game.primaryURL) || isCleanedCopy(item) {
                    set(id, .skipped("Already there"))
                    return
                }
            case .skip:
                return
            }
        }

        let free = DestinationDrive.freeSpace(output.deletingLastPathComponent().existingAncestor)
        if free > 0 && free < item.estimatedBytes + 256 * 1024 * 1024 {
            set(id, .failed("Not enough free space"))
            return
        }

        let relay = ProgressRelay { [weak self] v in self?.progress[id] = v }
        do {
            let bytes: Int64
            switch item.action {
            case .convert(let target):
                bytes = try await job.produce(item.game, to: target, output: output, compression: compression,
                                              log: log, relay: relay) { [weak self] phase in
                    Task { @MainActor in self?.set(id, phase == "Verifying" ? .verifying : .working(phase)) }
                }
            case .copy:
                set(id, .working("Copying"))
                let game = item.game
                bytes = try await Task.detached(priority: .userInitiated) { try Self.copy(game, to: output) }.value
            case .skip:
                return
            }
            if let i = items.firstIndex(where: { $0.id == id }) {
                items[i].outputBytes = bytes
                items[i].status = .verified
            }
        } catch {
            set(id, Task.isCancelled || error is CancellationError ? .cancelled : .failed(ConvertEngine.describe(error)))
        }
        progress[id] = nil
    }

    private func isCleanedCopy(_ item: OrganizeItem) -> Bool {
        ["v64", "n64", "sfc", "smc"].contains(item.game.primaryURL.pathExtension.lowercased())
    }

    /// Copies a game's files (an APFS clone on the same disk, so no extra space),
    /// fixing N64 byte order and removing SNES copier headers on the way.
    nonisolated static func copy(_ game: DetectedGame, to output: URL) throws -> Int64 {
        let fm = FileManager.default
        let dir = output.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let temp = try TempRegistry.makeTempDir(in: dir)
        defer { TempRegistry.remove(temp) }

        var staged: [(URL, URL)] = []
        for member in game.memberURLs {
            let isMain = member == game.primaryURL
            let name = isMain ? output.lastPathComponent : member.lastPathComponent
            let tempFile = temp.appendingPathComponent(name)
            try fm.copyItem(at: member, to: tempFile)
            if isMain { try cleanCartridge(tempFile, originalExtension: member.pathExtension.lowercased()) }
            try Task.checkCancellation()
            staged.append((tempFile, dir.appendingPathComponent(name)))
        }
        var bytes: Int64 = 0
        for (from, to) in staged {
            bytes += GameDetector.fileSize(from)
            if fm.fileExists(atPath: to.path) { _ = try fm.replaceItemAt(to, withItemAt: from) } else { try fm.moveItem(at: from, to: to) }
        }
        return bytes
    }

    /// N64: byte-swapped (.v64) and little-endian (.n64) dumps become big-endian
    /// .z64, the form No-Intro and most emulators use. SNES: a 512-byte copier
    /// header is removed.
    nonisolated static func cleanCartridge(_ file: URL, originalExtension ext: String) throws {
        guard ["v64", "n64", "z64", "sfc", "smc"].contains(ext) else { return }
        var data = try Data(contentsOf: file)
        if ["v64", "n64", "z64"].contains(ext), data.count >= 4 {
            let head = Array(data.prefix(4))
            if head == [0x37, 0x80, 0x40, 0x12] {            // byte-swapped
                data.withUnsafeMutableBytes { b in
                    var i = 0
                    while i + 1 < b.count { b.swapAt(i, i + 1); i += 2 }
                }
            } else if head == [0x40, 0x12, 0x37, 0x80] {     // little-endian words
                data.withUnsafeMutableBytes { b in
                    var i = 0
                    while i + 3 < b.count { b.swapAt(i, i + 3); b.swapAt(i + 1, i + 2); i += 4 }
                }
            } else {
                return
            }
        } else if ["sfc", "smc"].contains(ext), data.count % 1024 == 512 {
            data.removeFirst(512)
        } else {
            return
        }
        try data.write(to: file)
    }

    private func writePlaylists() {
        let discs = items.filter { $0.status == .verified && $0.platform.usesPlaylists && $0.game.discNumber != nil }
        let groups = Dictionary(grouping: discs) { "\($0.destination?.deletingLastPathComponent().path ?? "")|\($0.game.discGroup ?? "")" }
        for (_, group) in groups where group.count > 1 {
            let sorted = group.sorted { ($0.game.discNumber ?? 0) < ($1.game.discNumber ?? 0) }
            guard let dir = sorted.first?.destination?.deletingLastPathComponent(),
                  let name = sorted.first?.game.discGroup, !name.isEmpty else { continue }
            let list = sorted.compactMap { $0.destination?.lastPathComponent }.joined(separator: "\n") + "\n"
            try? list.write(to: dir.appendingPathComponent(name).appendingPathExtension("m3u"), atomically: true, encoding: .utf8)
        }
    }

    private func set(_ id: UUID, _ status: ConvertItem.Status) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].status = status }
    }

    private func entry(_ item: OrganizeItem) -> RunReport.Entry {
        let result: String
        switch item.status {
        case .verified: result = "Done"
        case .skipped(let why): result = "Skipped: \(why)"
        case .failed(let why): result = "Failed: \(why)"
        case .cancelled: result = "Cancelled"
        default: result = "Not run"
        }
        var to: String?
        if case .convert(let t) = item.action { to = t.label } else if case .copy = item.action { to = "Copy" }
        return RunReport.Entry(game: item.game.name, system: item.platform.displayName, from: item.game.format.label,
                               to: to, inputBytes: item.game.totalBytes, outputBytes: item.outputBytes,
                               result: result, output: item.destination?.path)
    }
}

extension URL {
    /// The nearest folder that exists (for free-space checks before folders are created).
    var existingAncestor: URL {
        var url = self
        while !FileManager.default.fileExists(atPath: url.path) && url.pathComponents.count > 1 {
            url = url.deletingLastPathComponent()
        }
        return url
    }
}
