import AppKit
import Foundation
import UserNotifications

// MARK: - Temp folders

/// Every conversion writes into a hidden temp folder next to its destination and
/// only moves the result into place once it has verified. The folders in use are
/// recorded so a crash or force-quit never leaves half-written files behind:
/// whatever is still listed at the next launch is removed.
enum TempRegistry {
    private static let key = "jobs.activeTempDirs"
    private static let lock = NSLock()

    static func makeTempDir(in parent: URL) throws -> URL {
        let dir = parent.appendingPathComponent(".macman-tmp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        update { $0.insert(dir.path) }
        return dir
    }

    static func remove(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
        update { $0.remove(dir.path) }
    }

    /// Called at launch: removes temp folders left by a run that never finished.
    static func cleanUpLeftovers() {
        let leftovers = lock.withLock { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
        for path in leftovers where path.contains(".macman-tmp-") {
            try? FileManager.default.removeItem(atPath: path)
        }
        lock.withLock { UserDefaults.standard.removeObject(forKey: key) }
        ArchiveExtractor.removeAllStaging()
    }

    private static func update(_ change: (inout Set<String>) -> Void) {
        lock.withLock {
            var set = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
            change(&set)
            UserDefaults.standard.set(Array(set), forKey: key)
        }
    }
}

// MARK: - Archives

/// Unpacks .zip, .7z and .rar with the bsdtar (libarchive) that ships with macOS.
enum ArchiveExtractor {
    static let bsdtar = URL(fileURLWithPath: "/usr/bin/bsdtar")

    static var stagingRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacMan/Unpacked", isDirectory: true)
    }

    static func extract(_ archive: URL) async throws -> URL {
        let dir = stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try await ToolRunner.run(executableURL: bsdtar, arguments: ["-xf", archive.path, "-C", dir.path])
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        return dir
    }

    static func removeAllStaging() {
        try? FileManager.default.removeItem(at: stagingRoot)
    }
}

// MARK: - Run report

struct RunReport: Codable {
    struct Entry: Codable {
        let game: String
        let system: String
        let from: String
        let to: String?
        let inputBytes: Int64
        let outputBytes: Int64?
        let result: String
        let output: String?
    }

    var date = Date()
    var entries: [Entry] = []

    var bytesSaved: Int64 {
        entries.reduce(0) { total, e in
            guard let out = e.outputBytes else { return total }
            return total + max(0, e.inputBytes - out)
        }
    }

    /// Saved as JSON in Application Support so past runs can be looked up.
    func save() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacMan/Reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: date).replacingOccurrences(of: ":", with: "-")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(self) {
            try? data.write(to: dir.appendingPathComponent("convert-\(stamp).json"))
        }
    }

    func csv() -> String {
        func field(_ s: String) -> String { "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"" }
        var lines = ["Game,System,From,To,Size before,Size after,Saved,Result,Output"]
        for e in entries {
            let saved = e.outputBytes.map { String(e.inputBytes - $0) } ?? ""
            lines.append([
                field(e.game), field(e.system), field(e.from), field(e.to ?? ""),
                String(e.inputBytes), e.outputBytes.map(String.init) ?? "", saved,
                field(e.result), field(e.output ?? ""),
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Dock, notifications, staying awake

@MainActor
enum SystemFeedback {
    private static var activity: NSObjectProtocol?
    private static var progressView: DockProgressView?

    /// Keeps the Mac awake while a batch runs (the display may still sleep).
    static func beginLongTask(reason: String) {
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: reason
        )
    }

    static func endLongTask() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    /// Shows a progress bar on the Dock icon; nil removes it.
    static func setDockProgress(_ fraction: Double?, remaining: Int) {
        let tile = NSApp.dockTile
        if let fraction {
            let view = progressView ?? DockProgressView(frame: NSRect(origin: .zero, size: tile.size))
            progressView = view
            view.fraction = fraction
            tile.contentView = view
            tile.badgeLabel = remaining > 0 ? "\(remaining)" : nil
        } else {
            tile.contentView = nil
            tile.badgeLabel = nil
            progressView = nil
        }
        tile.display()
    }

    static func notify(title: String, body: String) {
        // Notifications need a real app bundle (not available to command-line test runs).
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            )
        }
    }
}

private final class DockProgressView: NSView {
    var fraction: Double = 0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        let inset = bounds.width * 0.1
        let height = bounds.height * 0.11
        let track = NSRect(x: inset, y: bounds.height * 0.08, width: bounds.width - inset * 2, height: height)
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: track, xRadius: height / 2, yRadius: height / 2).fill()
        let fill = track.insetBy(dx: 2, dy: 2)
        let filled = NSRect(x: fill.minX, y: fill.minY, width: fill.width * CGFloat(min(max(fraction, 0), 1)), height: fill.height)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: filled, xRadius: fill.height / 2, yRadius: fill.height / 2).fill()
    }
}

// MARK: - Progress relay

/// Tool output arrives on background pipe queues, often many times a second.
/// Keeps only the newest progress value and hands it to the main actor at most
/// once per hop.
final class ProgressRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: Double?
    private var scheduled = false
    private let apply: @MainActor (Double) -> Void

    init(apply: @escaping @MainActor (Double) -> Void) {
        self.apply = apply
    }

    func report(_ value: Double) {
        let shouldSchedule: Bool = lock.withLock {
            latest = value
            if scheduled { return false }
            scheduled = true
            return true
        }
        guard shouldSchedule else { return }
        Task { @MainActor in
            let value: Double? = self.lock.withLock {
                self.scheduled = false
                return self.latest
            }
            if let value { self.apply(value) }
        }
    }

    private static let percentComplete = try! NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d+)?)%\s*complete"#)
    private static let anyPercent = try! NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d+)?)\s*%"#)

    /// Pulls a percentage out of a tool's log line. chdman prints
    /// "Compressing, 45.2% complete... (ratio=50.1%)", so "complete" wins over
    /// the first bare percentage.
    static func percent(in line: String) -> Double? {
        let range = NSRange(line.startIndex..., in: line)
        let matches = percentComplete.matches(in: line, range: range)
        let match = matches.last ?? (line.contains("ratio=") ? nil : anyPercent.matches(in: line, range: range).last)
        guard let match, let r = Range(match.range(at: 1), in: line), let value = Double(line[r]),
              value >= 0, value <= 100 else { return nil }
        return value / 100
    }
}

// MARK: - Safe output for Advanced tools

/// The Convert engine's safety path, for the per-format Advanced tools:
/// conflict policy → free-space check → write into a hidden temp folder →
/// optional verify → move every produced file into place. Cancel or a failure
/// never leaves a half-written file where the output should be.
enum SafeOutput {
    enum Outcome {
        case saved(URL)
        case skipped(URL)
    }

    @discardableResult
    static func write(
        to finalURL: URL,
        inputBytes: Int64 = 0,
        verify: (@Sendable (URL) async throws -> Void)? = nil,
        work: (URL) async throws -> Void
    ) async throws -> Outcome {
        let fm = FileManager.default
        var target = finalURL

        if fm.fileExists(atPath: target.path) {
            switch ConvertSettings.load().conflict {
            case .skip:
                return .skipped(target)
            case .rename:
                target = uniqueURL(for: target)
            case .overwrite:
                break
            case .overwriteIfBroken:
                if let verify, (try? await verify(target)) != nil { return .skipped(target) }
            }
        }

        let dir = target.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if inputBytes > 0,
           let values = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeNameKey]),
           let free = values.volumeAvailableCapacityForImportantUsage {
            let needed = inputBytes + 256 * 1024 * 1024
            if free < needed {
                throw ConvertError.notEnoughSpace(needed: needed, volume: values.volumeName ?? "this disk")
            }
        }

        let temp = try TempRegistry.makeTempDir(in: dir)
        defer { TempRegistry.remove(temp) }
        let tempFile = temp.appendingPathComponent(target.lastPathComponent)

        try await work(tempFile)
        try Task.checkCancellation()

        let produced = try fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
        guard !produced.isEmpty, produced.reduce(Int64(0), { $0 + GameDetector.fileSize($1) }) > 0 else {
            throw ConvertError.noOutput
        }
        // Tools that pick their own file name (nsz) still produce exactly one main file.
        let main = produced.first { $0.lastPathComponent == tempFile.lastPathComponent } ?? produced[0]
        if let verify {
            do { try await verify(main) } catch { throw ConvertError.notVerified }
        }

        for file in produced {
            let destination = file == main ? target : dir.appendingPathComponent(file.lastPathComponent)
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: file)
            } else {
                try fm.moveItem(at: file, to: destination)
            }
        }
        return .saved(target)
    }

    static func uniqueURL(for url: URL) -> URL {
        let dir = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var n = 2
        var candidate = url
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) (\(n))").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    /// One log line for the outcome, in the ✓ style the Advanced tools use.
    static func logLine(_ outcome: Outcome) -> String {
        switch outcome {
        case .saved(let url): return "✓ \(url.lastPathComponent)"
        case .skipped(let url): return "– \(url.lastPathComponent) is already there, skipped"
        }
    }
}
