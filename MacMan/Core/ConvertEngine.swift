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
        var report = RunReport()
        let queue = items.filter { $0.status == .waiting }.map(\.id)

        for (n, id) in queue.enumerated() {
            while isPaused && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            if Task.isCancelled { break }
            SystemFeedback.setDockProgress(Double(n) / Double(queue.count), remaining: queue.count - n)
            await process(id, settings: settings)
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

        let done = items.filter { $0.status == .verified }.count
        let failed = items.filter { if case .failed = $0.status { return true } else { return false } }.count
        var body = "\(done) converted · saved \(Bytes.string(report.bytesSaved))"
        if failed > 0 { body += " · \(failed) need a look" }
        if !NSApp.isActive { SystemFeedback.notify(title: "MacMan is done", body: body) }
    }

    private func process(_ id: UUID, settings: ConvertSettings) async {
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
                if (try? await verify(output, target: target, game: game, log: log)) != nil {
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

        // 3. Convert into a temp folder on the destination volume.
        let tempDir: URL
        do {
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            tempDir = try TempRegistry.makeTempDir(in: destDir)
        } catch {
            setStatus(id, .failed("Can't write to \(destDir.lastPathComponent): \(error.localizedDescription)"))
            return
        }
        defer { TempRegistry.remove(tempDir) }

        let relay = ProgressRelay { [weak self] value in self?.progress[id] = value }
        progress[id] = nil

        setStatus(id, .working(target.isUncompressed && FormatCatalog.keepsByDefault(game) ? "Unpacking" : "Converting"))
        let produced: URL
        do {
            produced = try await convert(game, to: target, tempOutput: tempDir.appendingPathComponent(output.lastPathComponent),
                                         tempDir: tempDir, settings: settings, log: log, relay: relay)
            guard fm.fileExists(atPath: produced.path), GameDetector.fileSize(produced) > 0 else { throw ConvertError.noOutput }
        } catch {
            if Task.isCancelled { setStatus(id, .cancelled) } else { setStatus(id, .failed(Self.describe(error))) }
            return
        }

        // 4. Verify before anything else happens.
        setStatus(id, .verifying)
        progress[id] = nil
        do {
            try await verify(produced, target: target, game: game, log: log)
        } catch {
            if Task.isCancelled { setStatus(id, .cancelled) } else { setStatus(id, .failed(ConvertError.notVerified.localizedDescription)) }
            return
        }
        if Task.isCancelled { setStatus(id, .cancelled); return }

        // 5. Move into place: the main file plus any companions (a .cue's .bin,
        //    a .gdi's tracks), all written with the final name into the temp folder.
        var outputBytes: Int64 = 0
        do {
            let producedFiles = try fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
            for file in producedFiles {
                let destination = file.standardizedFileURL == produced.standardizedFileURL
                    ? output : destDir.appendingPathComponent(file.lastPathComponent)
                outputBytes += GameDetector.fileSize(file)
                if fm.fileExists(atPath: destination.path) {
                    _ = try fm.replaceItemAt(destination, withItemAt: file)
                } else {
                    try fm.moveItem(at: file, to: destination)
                }
            }
        } catch {
            setStatus(id, .failed("Couldn't save \(output.lastPathComponent): \(error.localizedDescription)"))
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

    // MARK: Tools

    private func executable(_ toolID: String) throws -> URL {
        guard let url = detector.tool(id: toolID)?.executableURL else {
            throw ToolRunnerError.toolNotFound(toolID)
        }
        return url
    }

    private func convert(_ game: DetectedGame, to target: TargetFormat, tempOutput: URL, tempDir: URL,
                         settings: ConvertSettings, log: LogBuffer, relay: ProgressRelay) async throws -> URL {
        let input = game.primaryURL
        let onLine: @Sendable (String) -> Void = { line in
            log.append(line)
            if let p = ProgressRelay.percent(in: line) { relay.report(p) }
        }
        let smallest = settings.compression == .smallest

        switch target {
        case .chd:
            let media = Self.chdMedia(for: game)
            var chd = CHDManTool(executableURL: try executable("chdman"))
            if smallest { chd.codecs = media == .dvd ? CHDManTool.smallestDVDCodecs : CHDManTool.smallestCDCodecs }
            let op: CHDManOperation = media == .dvd
                ? .createDVD(input: input, output: tempOutput)
                : .createCD(input: input, output: tempOutput)
            try await chd.run(operation: op, onOutput: onLine)
            return tempOutput

        case .binCue:
            let chd = CHDManTool(executableURL: try executable("chdman"))
            try await chd.run(operation: .extractToCue(chd: input, cueOutput: tempOutput,
                                                       binOutput: tempOutput.deletingPathExtension().appendingPathExtension("bin")),
                              onOutput: onLine)
            return tempOutput

        case .gdi:
            let chd = CHDManTool(executableURL: try executable("chdman"))
            try await chd.run(operation: .extractToGDI(chd: input, gdiOutput: tempOutput), onOutput: onLine)
            return tempOutput

        case .iso where game.format == .chd:
            let chd = CHDManTool(executableURL: try executable("chdman"))
            try await chd.run(operation: .extractToISO(chd: input, output: tempOutput), onOutput: onLine)
            return tempOutput

        case .iso where game.format == .cso || game.format == .zso:
            let maxcso = MaxCSOTool(executableURL: try executable("maxcso"))
            try await maxcso.decompress(input: input, output: tempOutput, onOutput: onLine)
            return tempOutput

        case .rvz, .iso:
            let dolphin = DolphinTool(executableURL: try executable("dolphin-tool"))
            try await dolphin.convert(input: input, output: tempOutput, format: target == .rvz ? .rvz : .iso,
                                      compression: .zstd, compressionLevel: smallest ? 19 : 5, onOutput: onLine)
            return tempOutput

        case .nsp, .xci:
            let nsz = NszTool(executableURL: try executable("nsz"), keysURL: Self.switchKeysURL())
            return try await nsz.decompress(input: input, outputDir: tempDir,
                                            onLog: { log.append($0) },
                                            onProgress: { p, _ in if let p { relay.report(p) } })

        case .z3ds:
            guard let kind = Z3DS.kind(of: input) else { throw Z3DS.Z3DSError.notA3DSFile }
            try await Task.detached(priority: .userInitiated) {
                try Z3DS.compress(input: input, output: tempOutput, kind: kind) { relay.report($0) }
            }.value
            return tempOutput

        case .wua:
            try await WUA.pack(game.wiiUTitles, output: tempOutput) { relay.report($0) }
            return tempOutput

        case .original3DS:
            try await Task.detached(priority: .userInitiated) {
                try Z3DS.decompress(input: input, output: tempOutput) { relay.report($0) }
            }.value
            return tempOutput

        case .wud:
            guard let java = WiiUTool.findJava(), let jar = WiiUTool.jarURL() else {
                throw ToolRunnerError.toolNotFound("JWUDTool")
            }
            try await WiiUTool(javaURL: java, jarURL: jar).run(operation: .decompress(input: input, output: tempOutput),
                                                              onOutput: onLine)
            return tempOutput

        case .wbfs:
            let wit = WitTool(executableURL: try executable("wit"))
            try await wit.convert(input: input, output: tempOutput, format: .wbfs, onOutput: onLine)
            return tempOutput

        case .cso, .zso:
            let maxcso = MaxCSOTool(executableURL: try executable("maxcso"))
            try await maxcso.compress(input: input, output: tempOutput, zso: target == .zso, onOutput: onLine)
            return tempOutput

        case .nsz, .xcz:
            let nsz = NszTool(executableURL: try executable("nsz"), keysURL: Self.switchKeysURL())
            var options = NszOptions()
            options.verification = .quick
            return try await nsz.compress(input: input, outputDir: tempDir, options: options,
                                          onLog: { log.append($0) },
                                          onProgress: { p, _ in if let p { relay.report(p) } })

        case .wux:
            guard let java = WiiUTool.findJava(), let jar = WiiUTool.jarURL() else {
                throw ToolRunnerError.toolNotFound("JWUDTool")
            }
            try await WiiUTool(javaURL: java, jarURL: jar).run(operation: .compress(input: input, output: tempOutput),
                                                              onOutput: onLine)
            return tempOutput
        }
    }

    /// Checks a finished file with the tool that understands it. Throws if it's damaged.
    ///
    /// Compressed output is read back in full. Unpacked output can't be checked
    /// against anything inside itself; the unpacking tool already checked the
    /// compressed data as it read it, so the file only has to be there.
    private func verify(_ file: URL, target: TargetFormat, game: DetectedGame, log: LogBuffer) async throws {
        let onLine: @Sendable (String) -> Void = { log.append($0) }
        if target.isUncompressed && game.format != .iso {
            guard GameDetector.fileSize(file) > 0 else { throw ConvertError.notVerified }
            return
        }
        switch target {
        case .chd:
            try await CHDManTool(executableURL: try executable("chdman")).verify(input: file, onOutput: onLine)
        case .binCue, .gdi, .nsp, .xci, .wud, .original3DS:
            guard GameDetector.fileSize(file) > 0 else { throw ConvertError.notVerified }
        case .wua:
            try await Task.detached(priority: .userInitiated) { try WUA.verify(file) }.value
        case .z3ds:
            // Unpack the whole file again and compare it with the original.
            let source = game.primaryURL
            let matches = try await Task.detached(priority: .userInitiated) {
                try Z3DS.decompress(input: file, output: nil) == Z3DS.crc32(of: source)
            }.value
            guard matches else { throw ConvertError.notVerified }
        case .rvz, .iso:
            try await DolphinTool(executableURL: try executable("dolphin-tool")).verify(input: file, onOutput: onLine)
        case .wbfs:
            try await WitTool(executableURL: try executable("wit")).verify(input: file, onOutput: onLine)
        case .cso, .zso:
            try await MaxCSOTool(executableURL: try executable("maxcso")).check(input: file, onOutput: onLine)
        case .nsz, .xcz:
            // nsz already verified the file while writing it (-Q).
            break
        case .wux:
            guard GameDetector.fileSize(file) > 0 else { throw ConvertError.notVerified }
        }
    }

    static func chdMedia(for game: DetectedGame) -> CHDManTool.DiscMedia {
        guard game.format == .iso else { return .cd }
        switch game.system {
        case .psp, .gamecube, .wii, .nintendoDisc: return .dvd
        case .ps2: return CHDManTool.detectMedia(forISO: game.primaryURL)
        default: return .cd
        }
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
