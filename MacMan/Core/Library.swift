import CryptoKit
import Foundation

// MARK: - DAT library

/// Every No-Intro and Redump DAT in the user's DAT folder, indexed by hash.
///
/// The user points MacMan at a folder once (by default MacMan keeps its own in
/// Application Support). All DATs in it are parsed and matched together, so no
/// one has to pick "the PS2 DAT" before checking PS2 games. The parsed index is
/// cached on disk and rebuilt only when a DAT file changes.
final class DATLibrary: @unchecked Sendable {
    struct DAT: Codable, Identifiable {
        var id: String { path }
        let name: String
        let path: String
        let games: Int
        var version: String = ""
        var date: String = ""
        var url: URL { URL(fileURLWithPath: path) }

        /// "v20261115-123456" style versions read better as a date.
        var versionLabel: String {
            if !date.isEmpty { return date }
            return version
        }
    }

    struct Rom: Codable {
        let dat: Int32
        let game: String
        let name: String
        let size: Int64
        let crc: String
        let sha1: String
    }

    let dats: [DAT]
    let roms: [Rom]
    private let bySHA1: [String: [Int]]
    private let byCRCSize: [String: [Int]]
    private let byCRC: [String: [Int]]
    private let byGameName: [String: [Int]]

    var gameCount: Int { dats.reduce(0) { $0 + $1.games } }

    init(dats: [DAT], roms: [Rom]) {
        self.dats = dats
        self.roms = roms
        var sha: [String: [Int]] = [:], crcSize: [String: [Int]] = [:], crc: [String: [Int]] = [:]
        var names: [String: [Int]] = [:]
        for (i, rom) in roms.enumerated() {
            if !rom.sha1.isEmpty { sha[rom.sha1, default: []].append(i) }
            if !rom.crc.isEmpty {
                crcSize["\(rom.crc):\(rom.size)", default: []].append(i)
                crc[rom.crc, default: []].append(i)
            }
            names[rom.game.lowercased(), default: []].append(i)
        }
        bySHA1 = sha
        byCRCSize = crcSize
        byCRC = crc
        byGameName = names
    }

    /// DAT rows a hashed piece matches: by SHA-1 when there is one, else CRC + size.
    func matches(_ piece: HashedPiece) -> [Int] {
        if !piece.sha1.isEmpty, let hits = bySHA1[piece.sha1] { return hits }
        if !piece.crc.isEmpty, piece.size > 0, let hits = byCRCSize["\(piece.crc):\(piece.size)"] { return hits }
        if !piece.crc.isEmpty, piece.size == 0 {
            // dolphin-tool reports no size; fall back to CRC alone.
            return byCRC[piece.crc] ?? []
        }
        return []
    }

    func roms(ofGameNamed name: String) -> [Int] { byGameName[name.lowercased()] ?? [] }

    // MARK: Folder

    static let folderKey = "library.datFolder"

    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacMan/DATs", isDirectory: true)
    }

    static var folder: URL {
        let custom = UserDefaults.standard.string(forKey: folderKey) ?? ""
        return custom.isEmpty ? defaultFolder : URL(fileURLWithPath: custom, isDirectory: true)
    }

    /// Copies DAT files into the library folder. A .zip (like No-Intro's daily
    /// pack) is unpacked into it.
    static func importFiles(_ urls: [URL]) async throws {
        let dest = folder
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        for url in urls {
            if url.pathExtension.lowercased() == "zip" {
                let sub = dest.appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
                try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                try await ToolRunner.run(executableURL: ArchiveExtractor.bsdtar, arguments: ["-xf", url.path, "-C", sub.path])
            } else {
                let target = dest.appendingPathComponent(url.lastPathComponent)
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                try FileManager.default.copyItem(at: url, to: target)
            }
        }
    }

    // MARK: Loading with an on-disk cache

    private struct CachedIndex: Codable {
        /// Bumped when the cached layout changes, so old caches are rebuilt.
        var format = 2
        let signature: [String]
        let dats: [DAT]
        let roms: [Rom]
    }

    private static var cacheURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacMan/dat-index.plist")
    }

    static func datFiles(in folder: URL) -> [URL] {
        GameDetector.expand([folder]).filter { ["dat", "xml"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.path < $1.path }
    }

    /// Loads the library, reusing the cached index if no DAT changed.
    static func load(progress: @escaping @Sendable (String) -> Void = { _ in }) throws -> DATLibrary {
        let files = datFiles(in: folder)
        let signature = files.map { url -> String in
            let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(url.path)|\(v?.fileSize ?? 0)|\(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }

        if let data = try? Data(contentsOf: cacheURL),
           let cached = try? PropertyListDecoder().decode(CachedIndex.self, from: data),
           cached.format == 2, cached.signature == signature {
            return DATLibrary(dats: cached.dats, roms: cached.roms)
        }

        var dats: [DAT] = []
        var roms: [Rom] = []
        for (i, file) in files.enumerated() {
            progress("Reading \(file.deletingPathExtension().lastPathComponent) (\(i + 1) of \(files.count))…")
            guard let dat = try? RomVerifier.parseDAT(url: file), !dat.entries.isEmpty else { continue }
            let index = Int32(dats.count)
            dats.append(DAT(name: dat.header.isEmpty ? file.deletingPathExtension().lastPathComponent : dat.header,
                            path: file.path,
                            games: Set(dat.entries.map(\.gameName)).count,
                            version: dat.version, date: dat.date))
            for e in dat.entries {
                roms.append(Rom(dat: index, game: e.gameName, name: e.romName, size: Int64(e.size ?? 0),
                                crc: e.crc32?.lowercased() ?? "", sha1: e.sha1?.lowercased() ?? ""))
            }
        }

        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        if let data = try? encoder.encode(CachedIndex(signature: signature, dats: dats, roms: roms)) {
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cacheURL)
        }
        return DATLibrary(dats: dats, roms: roms)
    }
}

// MARK: - Hashing

/// One hashed piece of a game: a file, a CD track inside a CHD, or a zip entry.
struct HashedPiece: Codable, Hashable {
    /// The piece's own file name (a track's name inside a CHD is generic).
    let name: String
    let size: Int64
    let crc: String
    let sha1: String
    /// Hashes without a copier/iNES header, for cartridges that carry one.
    var headerless: [String]? = nil  // [crc, sha1, size]

    var headerlessPiece: HashedPiece? {
        guard let h = headerless, h.count == 3 else { return nil }
        return HashedPiece(name: name, size: Int64(h[2]) ?? 0, crc: h[0], sha1: h[1])
    }
}

/// Remembers hashes by path + size + modification date, so a re-check is instant.
final class HashCache: @unchecked Sendable {
    static let shared = HashCache()
    private let lock = NSLock()
    private var entries: [String: [HashedPiece]] = [:]
    private var loaded = false
    private var dirty = false

    private var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacMan/hash-cache.plist")
    }

    static func key(_ file: URL) -> String? {
        guard let v = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = v.fileSize, let date = v.contentModificationDate else { return nil }
        return "\(file.path)|\(size)|\(date.timeIntervalSince1970)"
    }

    func get(_ key: String) -> [HashedPiece]? {
        lock.withLock {
            loadIfNeeded()
            return entries[key]
        }
    }

    func set(_ key: String, _ pieces: [HashedPiece]) {
        lock.withLock {
            loadIfNeeded()
            entries[key] = pieces
            dirty = true
        }
    }

    func save() {
        lock.withLock {
            guard dirty else { return }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            if let data = try? encoder.encode(entries) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url)
            }
            dirty = false
        }
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: url) {
            entries = (try? PropertyListDecoder().decode([String: [HashedPiece]].self, from: data)) ?? [:]
        }
    }
}

enum PieceHasher {
    /// CRC32, SHA-1 and size of a file, optionally skipping a leading header.
    static func hash(_ url: URL, skip: Int = 0) throws -> HashedPiece {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        if skip > 0 { try handle.seek(toOffset: UInt64(skip)) }
        var crc = CRC32()
        var sha = Insecure.SHA1()
        var size: Int64 = 0
        while true {
            try Task.checkCancellation()
            guard let data = try handle.read(upToCount: 4 * 1024 * 1024), !data.isEmpty else { break }
            data.withUnsafeBytes { buf in
                if let p = buf.bindMemory(to: UInt8.self).baseAddress { crc.update(bytes: p, count: data.count) }
            }
            sha.update(data: data)
            size += Int64(data.count)
        }
        return HashedPiece(name: url.lastPathComponent, size: size,
                           crc: String(format: "%08x", crc.finalValue),
                           sha1: sha.finalize().map { String(format: "%02x", $0) }.joined())
    }

    /// Hash of a single file, from the cache when the file hasn't changed.
    static func cachedHash(_ url: URL) throws -> HashedPiece {
        let key = HashCache.key(url)
        if let key, let hit = HashCache.shared.get(key)?.first { return hit }
        let piece = try hash(url)
        if let key { HashCache.shared.set(key, [piece]) }
        return piece
    }

    /// Size of a header No-Intro leaves out, if this cartridge file has one.
    static func headerSize(_ url: URL) -> Int {
        let ext = url.pathExtension.lowercased()
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        let head = Array((try? handle.read(upToCount: 16)) ?? Data())
        let size = GameDetector.fileSize(url)
        switch ext {
        case "nes" where head.starts(with: [0x4E, 0x45, 0x53, 0x1A]): return 16
        case "fds" where head.starts(with: [0x46, 0x44, 0x53, 0x1A]): return 16
        case "sfc", "smc" where size % 1024 == 512: return 512
        case "a78" where head.count >= 10 && String(decoding: head[1..<10], as: UTF8.self) == "ATARI7800": return 128
        case "lnx" where head.starts(with: Array("LYNX".utf8)): return 64
        default: return 0
        }
    }
}

// MARK: - Container hashing

/// Paths to the tools that can look inside compressed files.
struct HashingTools: Sendable {
    var chdman: URL?
    var dolphinTool: URL?
    var maxcso: URL?
}

enum ContainerHasher {
    static var scratch: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacMan/Hashing", isDirectory: true)
    }

    /// The pieces that make up one game, hashed the way the DATs list them.
    /// nil means MacMan can't look inside this kind of file (yet).
    static func pieces(for item: CheckItem, tools: HashingTools) async throws -> [HashedPiece]? {
        let primary = item.primaryURL
        if let key = HashCache.key(primary), let cached = HashCache.shared.get(key), item.members.count <= 1 {
            return cached
        }

        let result: [HashedPiece]?
        switch item.kind {
        case .archive:
            result = try await archivePieces(primary)
        case .game(let game):
            switch game.format {
            case .binCue, .gdi:
                result = try item.members.filter { !["cue", "gdi"].contains($0.pathExtension.lowercased()) }
                    .map { try PieceHasher.cachedHash($0) }
            case .chd:
                result = try await chdPieces(primary, tools: tools)
            case .rvz, .gcz, .wia:
                result = try await dolphinPieces(primary, tools: tools)
            case .cso, .zso:
                result = try await csoPieces(primary, tools: tools)
            case .nsz, .xcz, .wux, .wua, .ecm, .z3ds, .wiiUFolder:
                result = nil
            case .cartridge:
                var piece = try PieceHasher.hash(primary)
                let header = PieceHasher.headerSize(primary)
                if header > 0 {
                    let bare = try PieceHasher.hash(primary, skip: header)
                    piece.headerless = [bare.crc, bare.sha1, String(bare.size)]
                }
                result = [piece]
            default:
                result = [try PieceHasher.hash(primary)]
            }
        }

        if let result, item.members.count <= 1, let key = HashCache.key(primary) {
            HashCache.shared.set(key, result)
        }
        return result
    }

    /// CHDs are unpacked one file per track, which is how Redump lists them.
    private static func chdPieces(_ url: URL, tools: HashingTools) async throws -> [HashedPiece]? {
        guard let chdman = tools.chdman else { return nil }
        let dir = scratch.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        if CHDHeader.media(of: url) == .dvd {
            let iso = dir.appendingPathComponent("disc.iso")
            try await ToolRunner.run(executableURL: chdman, arguments: ["extractdvd", "-f", "-i", url.path, "-o", iso.path])
            return [try PieceHasher.hash(iso)]
        }
        let cue = dir.appendingPathComponent("disc.cue")
        try await ToolRunner.run(executableURL: chdman,
                                 arguments: ["extractcd", "-f", "-sb", "-i", url.path, "-o", cue.path,
                                             "-ob", dir.appendingPathComponent("disc (Track %t).bin").path])
        let tracks = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "bin" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return try tracks.map { try PieceHasher.hash($0) }
    }

    /// `dolphin-tool verify` reports the hashes of the uncompressed disc.
    private static func dolphinPieces(_ url: URL, tools: HashingTools) async throws -> [HashedPiece]? {
        guard let tool = tools.dolphinTool else { return nil }
        let out = try await ToolRunner.run(executableURL: tool, arguments: ["verify", "-i", url.path])
        let text = out.stdout + "\n" + out.stderr
        let crc = firstHex(in: text, length: 8, label: "crc32") ?? ""
        let sha = firstHex(in: text, length: 40, label: "sha1") ?? ""
        guard !crc.isEmpty || !sha.isEmpty else { return nil }
        return [HashedPiece(name: url.lastPathComponent, size: 0, crc: crc, sha1: sha)]
    }

    /// `maxcso --crc` gives the uncompressed CRC32; the size is in the CSO header.
    private static func csoPieces(_ url: URL, tools: HashingTools) async throws -> [HashedPiece]? {
        guard let maxcso = tools.maxcso else { return nil }
        let out = try await ToolRunner.run(executableURL: maxcso, arguments: ["--crc", url.path])
        guard let crc = firstHex(in: out.stdout + out.stderr, length: 8, label: "crc32") else { return nil }
        var size: Int64 = 0
        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if let head = try? handle.read(upToCount: 16), head.count == 16 {
                size = head[8..<16].reversed().reduce(Int64(0)) { ($0 << 8) | Int64($1) }
            }
        }
        return [HashedPiece(name: url.lastPathComponent, size: size, crc: crc, sha1: "")]
    }

    /// Zip files list each entry's CRC32 and size, so nothing needs unpacking.
    /// 7z and rar are unpacked to a scratch folder and hashed.
    private static func archivePieces(_ url: URL) async throws -> [HashedPiece]? {
        if url.pathExtension.lowercased() == "zip" {
            let out = try await ToolRunner.run(executableURL: URL(fileURLWithPath: "/usr/bin/unzip"), arguments: ["-v", url.path])
            var pieces: [HashedPiece] = []
            for line in out.stdout.components(separatedBy: "\n") {
                let cols = line.split(separator: " ", maxSplits: 7, omittingEmptySubsequences: true)
                guard cols.count == 8, let size = Int64(cols[0]), cols[6].count == 8,
                      cols[6].allSatisfy(\.isHexDigit), !cols[7].hasSuffix("/") else { continue }
                pieces.append(HashedPiece(name: String(cols[7]), size: size, crc: cols[6].lowercased(), sha1: ""))
            }
            return pieces.isEmpty ? nil : pieces
        }
        let dir = try await ArchiveExtractor.extract(url)
        defer { try? FileManager.default.removeItem(at: dir) }
        return try GameDetector.expand([dir]).map { try PieceHasher.hash($0) }
    }

    private static func firstHex(in text: String, length: Int, label: String) -> String? {
        let pattern = try! NSRegularExpression(pattern: "(?i)\(label)[^0-9a-f]*([0-9a-f]{\(length)})\\b")
        let range = NSRange(text.startIndex..., in: text)
        if let m = pattern.firstMatch(in: text, range: range), let r = Range(m.range(at: 1), in: text) {
            return text[r].lowercased()
        }
        return nil
    }
}

// MARK: - Checking

/// One thing to check: a game (possibly several files) or an archive.
struct CheckItem: Identifiable {
    enum Kind {
        case game(DetectedGame)
        case archive
    }

    let id = UUID()
    let name: String
    let primaryURL: URL
    let members: [URL]
    let kind: Kind
    var totalBytes: Int64 { members.reduce(0) { $0 + GameDetector.fileSize($1) } }

    static func items(from urls: [URL]) -> [CheckItem] {
        let files = GameDetector.expand(urls)
        let archives = files.filter { GameDetector.archiveExtensions.contains($0.pathExtension.lowercased()) }
        let others = files.filter { !GameDetector.archiveExtensions.contains($0.pathExtension.lowercased()) }
        var items = GameDetector.scan(others).map {
            CheckItem(name: $0.name, primaryURL: $0.primaryURL, members: $0.memberURLs, kind: .game($0))
        }
        items += archives.map {
            CheckItem(name: $0.deletingPathExtension().lastPathComponent, primaryURL: $0, members: [$0], kind: .archive)
        }
        return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Container formats are named after the game ("Game (USA).chd"); loose
    /// files are named after the DAT's rom ("Game (USA).sfc").
    var isContainer: Bool {
        switch kind {
        case .archive: return true
        case .game(let g):
            switch g.format {
            case .chd, .rvz, .gcz, .wia, .cso, .zso: return true
            default: return false
            }
        }
    }
}

struct LibraryResult: Identifiable {
    enum Kind: Int, CaseIterable {
        case verified, wrongName, notInDATs, duplicate, damaged, notChecked

        var title: String {
            switch self {
            case .verified: return "Verified"
            case .wrongName: return "Wrong name"
            case .notInDATs: return "Not in your DATs"
            case .duplicate: return "Duplicate"
            case .damaged: return "Damaged"
            case .notChecked: return "Not checked"
            }
        }
    }

    /// A file rename that makes the name match the DAT.
    struct Rename {
        let from: URL
        let to: URL
    }

    let id = UUID()
    let item: CheckItem
    var kind: Kind
    var detail: String
    var matchedGame: String?
    var datIndex: Int32?
    var renames: [Rename] = []
    /// .cue / .gdi files whose FILE lines must follow the renamed tracks.
    var sheet: URL?
}

enum LibraryChecker {
    /// Decides what a game's hashed pieces mean against the library.
    static func evaluate(_ item: CheckItem, pieces: [HashedPiece]?, library: DATLibrary) -> LibraryResult {
        guard let pieces, !pieces.isEmpty else {
            return LibraryResult(item: item, kind: .notChecked,
                                 detail: "MacMan can't look inside this kind of file yet")
        }

        // Which DAT rows each piece matches (headerless variant as a fallback).
        let perPiece: [[Int]] = pieces.map { piece in
            let direct = library.matches(piece)
            if !direct.isEmpty { return direct }
            return piece.headerlessPiece.map { library.matches($0) } ?? []
        }

        // A game matches when every piece belongs to the same DAT game.
        let gameKeys = perPiece.map { Set($0.map { "\(library.roms[$0].dat)|\(library.roms[$0].game)" }) }
        let common = gameKeys.dropFirst().reduce(gameKeys.first ?? []) { $0.intersection($1) }

        guard let key = common.sorted().first else {
            if perPiece.contains(where: { !$0.isEmpty }) {
                return LibraryResult(item: item, kind: .damaged,
                                     detail: "Some tracks match a known game and some don't. Likely a bad or modified dump.")
            }
            if let named = library.roms(ofGameNamed: item.name).first {
                let rom = library.roms[named]
                return LibraryResult(item: item, kind: .damaged,
                                     detail: "Named like \(rom.game), but the data doesn't match. Likely a bad or modified dump.",
                                     matchedGame: rom.game, datIndex: rom.dat)
            }
            return LibraryResult(item: item, kind: .notInDATs,
                                 detail: "No match. Could be a hack, a translation, a bad dump, or a DAT you don't have.")
        }

        let parts = key.split(separator: "|", maxSplits: 1)
        let dat = Int32(parts[0]) ?? 0
        let gameName = String(parts[1])
        var result = LibraryResult(item: item, kind: .verified, detail: library.dats[Int(dat)].name,
                                   matchedGame: gameName, datIndex: dat)

        // Work out the renames that would make the names match the DAT.
        var renames: [LibraryResult.Rename] = []
        let dir = item.primaryURL.deletingLastPathComponent()
        if item.isContainer {
            let wanted = gameName + "." + item.primaryURL.pathExtension
            if item.primaryURL.lastPathComponent != wanted {
                renames.append(.init(from: item.primaryURL, to: dir.appendingPathComponent(wanted)))
            }
        } else {
            let trackFiles = item.members.filter { !["cue", "gdi"].contains($0.pathExtension.lowercased()) }
            for (file, rows) in zip(trackFiles, perPiece) {
                let rom = rows.map { library.roms[$0] }.first { $0.game == gameName && $0.dat == dat }
                if let rom, rom.name != file.lastPathComponent {
                    renames.append(.init(from: file, to: dir.appendingPathComponent(rom.name)))
                }
            }
            if case .game(let g) = item.kind, g.format == .binCue || g.format == .gdi {
                result.sheet = item.primaryURL
                let wanted = gameName + "." + item.primaryURL.pathExtension
                if item.primaryURL.lastPathComponent != wanted {
                    renames.append(.init(from: item.primaryURL, to: dir.appendingPathComponent(wanted)))
                }
            }
        }
        if !renames.isEmpty {
            result.kind = .wrongName
            result.renames = renames
            result.detail = "Official name: \(gameName)"
        }
        return result
    }

    /// Marks every match after the first of the same DAT game as a duplicate.
    static func markDuplicates(_ results: inout [LibraryResult]) {
        var seen: [String: String] = [:]
        for i in results.indices where results[i].kind == .verified || results[i].kind == .wrongName {
            guard let game = results[i].matchedGame, let dat = results[i].datIndex else { continue }
            let key = "\(dat)|\(game)"
            if let first = seen[key] {
                results[i].kind = .duplicate
                results[i].detail = "Same game as \(first)"
                results[i].renames = []
            } else {
                seen[key] = results[i].item.primaryURL.lastPathComponent
            }
        }
    }

    /// Renames files to their DAT names and rewrites the .cue/.gdi to match.
    /// Never overwrites: a name that's already taken leaves the game as it was.
    static func applyRenames(_ result: LibraryResult) throws -> URL {
        let fm = FileManager.default
        for r in result.renames where r.from != r.to && fm.fileExists(atPath: r.to.path) {
            throw NSError(domain: "Rename", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(r.to.lastPathComponent) already exists"])
        }
        var newPrimary = result.item.primaryURL
        if let sheet = result.sheet, let text = CueSheet.readText(sheet) {
            var updated = text
            for r in result.renames where r.from != sheet {
                updated = updated.replacingOccurrences(of: r.from.lastPathComponent, with: r.to.lastPathComponent)
            }
            if updated != text { try updated.write(to: sheet, atomically: true, encoding: .utf8) }
        }
        for r in result.renames {
            try fm.moveItem(at: r.from, to: r.to)
            if r.from == result.item.primaryURL { newPrimary = r.to }
        }
        return newPrimary
    }

    // MARK: Missing games and fixdats

    struct Missing: Identifiable {
        let id: Int32
        let datName: String
        let have: Int
        let total: Int
        let missingGames: [String]
    }

    /// For every DAT that matched at least one game: what the DAT has that you don't.
    static func missing(results: [LibraryResult], library: DATLibrary) -> [Missing] {
        var have: [Int32: Set<String>] = [:]
        for r in results {
            if let dat = r.datIndex, let game = r.matchedGame, r.kind != .damaged {
                have[dat, default: []].insert(game)
            }
        }
        var all: [Int32: Set<String>] = [:]
        for rom in library.roms where have[rom.dat] != nil { all[rom.dat, default: []].insert(rom.game) }
        return have.keys.sorted().map { dat in
            let games = all[dat] ?? []
            let owned = have[dat] ?? []
            return Missing(id: dat, datName: library.dats[Int(dat)].name, have: owned.count, total: games.count,
                           missingGames: games.subtracting(owned).sorted())
        }
    }

    /// A Logiqx-format fixdat listing the missing games, readable by RomVault, Igir and clrmamepro.
    static func fixdat(_ missing: Missing, library: DATLibrary) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        let wanted = Set(missing.missingGames)
        var byGame: [String: [DATLibrary.Rom]] = [:]
        for rom in library.roms where rom.dat == missing.id && wanted.contains(rom.game) {
            byGame[rom.game, default: []].append(rom)
        }
        var xml = """
        <?xml version="1.0"?>
        <!DOCTYPE datafile PUBLIC "-//Logiqx//DTD ROM Management Datafile//EN" "http://www.logiqx.com/Dats/datafile.dtd">
        <datafile>
        \t<header>
        \t\t<name>fixDat_\(esc(missing.datName))</name>
        \t\t<description>Missing games from \(esc(missing.datName)), made by MacMan</description>
        \t</header>

        """
        for game in missing.missingGames {
            xml += "\t<game name=\"\(esc(game))\">\n\t\t<description>\(esc(game))</description>\n"
            for rom in byGame[game] ?? [] {
                xml += "\t\t<rom name=\"\(esc(rom.name))\" size=\"\(rom.size)\" crc=\"\(rom.crc)\""
                if !rom.sha1.isEmpty { xml += " sha1=\"\(rom.sha1)\"" }
                xml += "/>\n"
            }
            xml += "\t</game>\n"
        }
        return xml + "</datafile>\n"
    }
}
