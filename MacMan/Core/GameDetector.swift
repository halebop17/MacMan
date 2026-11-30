import Foundation

// MARK: - Systems and source formats

/// The console a dropped game belongs to, as far as MacMan can tell.
enum GameSystem: String, Codable, CaseIterable {
    case ps1, ps2, psp
    case saturn, segaCD, dreamcast
    case neoGeoCD, threeDO, pcEngineCD, cdi
    /// A CD-based game MacMan can't pin to one system (PC Engine CD, 3DO, …).
    /// It still converts to CHD; only the badge is generic.
    case cdGeneric
    /// A DVD-based disc image (from a CHD) whose system isn't known.
    case dvdGeneric
    case gamecube, wii
    /// A compressed GameCube or Wii image whose header MacMan can't read directly.
    case nintendoDisc
    case wiiU
    case nintendoSwitch
    case n3ds
    case xbox
    case cartridge
    case unknown

    /// Short label for the row badge.
    var badge: String {
        switch self {
        case .ps1: return "PS1"
        case .ps2: return "PS2"
        case .psp: return "PSP"
        case .saturn: return "Saturn"
        case .segaCD: return "Sega CD"
        case .dreamcast: return "DC"
        case .neoGeoCD: return "NGCD"
        case .threeDO: return "3DO"
        case .pcEngineCD: return "PCE CD"
        case .cdi: return "CD-i"
        case .cdGeneric: return "CD"
        case .dvdGeneric: return "DVD"
        case .gamecube: return "GC"
        case .wii: return "Wii"
        case .nintendoDisc: return "GC/Wii"
        case .wiiU: return "Wii U"
        case .nintendoSwitch: return "Switch"
        case .n3ds: return "3DS"
        case .xbox: return "Xbox"
        case .cartridge: return "ROM"
        case .unknown: return "?"
        }
    }

    var displayName: String {
        switch self {
        case .ps1: return "PlayStation"
        case .ps2: return "PlayStation 2"
        case .psp: return "PSP"
        case .saturn: return "Saturn"
        case .segaCD: return "Sega CD"
        case .dreamcast: return "Dreamcast"
        case .neoGeoCD: return "Neo Geo CD"
        case .threeDO: return "3DO"
        case .pcEngineCD: return "PC Engine CD"
        case .cdi: return "CD-i"
        case .cdGeneric: return "CD game"
        case .dvdGeneric: return "DVD game"
        case .gamecube: return "GameCube"
        case .wii: return "Wii"
        case .nintendoDisc: return "GameCube or Wii"
        case .wiiU: return "Wii U"
        case .nintendoSwitch: return "Switch"
        case .n3ds: return "3DS"
        case .xbox: return "Xbox"
        case .cartridge: return "Cartridge"
        case .unknown: return "Unknown"
        }
    }

    /// Systems whose multi-disc games get an .m3u playlist.
    var usesPlaylists: Bool {
        switch self {
        case .ps1, .ps2, .saturn, .segaCD, .dreamcast, .cdGeneric, .neoGeoCD, .threeDO, .pcEngineCD, .cdi: return true
        default: return false
        }
    }
}

enum SourceFormat: String, Codable {
    case binCue, gdi, iso, img, bin
    case wbfs, ciso, gcz, wia, rvz
    case chd, cso, zso, ecm
    case wud, wux, wua
    case nsp, xci, nsz, xcz
    case threeDS
    /// A decrypted Wii U title folder (code / content / meta).
    case wiiUFolder
    /// Azahar's compressed 3DS container (.zcci, .zcia, .z3dsx, .zcxi).
    case z3ds
    case cartridge

    var label: String {
        switch self {
        case .binCue: return "BIN/CUE"
        case .gdi: return "GDI"
        case .threeDS: return "3DS"
        case .z3ds: return "Z3DS"
        case .wiiUFolder: return "Folder"
        case .cartridge: return "ROM"
        default: return rawValue.uppercased()
        }
    }
}

/// One game found in a drop. A BIN/CUE set or a GDI with its tracks is one game.
struct DetectedGame: Identifiable, Hashable {
    let id = UUID()
    /// Display name: the file name without its extension.
    let name: String
    let system: GameSystem
    let format: SourceFormat
    /// The file handed to the conversion tool (the .cue, .gdi, .iso, …).
    let primaryURL: URL
    /// Every file that makes up the game (a .cue and all its .bins).
    let memberURLs: [URL]
    let totalBytes: Int64
    /// "(Disc 2)" → 2, for multi-disc playlists.
    let discNumber: Int?
    /// The name with the disc tag removed, shared by every disc of one game.
    let discGroup: String?
    /// Set when the game was unpacked from an archive; the archive is the "original".
    var sourceArchive: URL? = nil
    /// Wii U title folders that belong to this game (base, update, DLC).
    var wiiUTitles: [WiiUTitle] = []
    /// For a zipped cartridge ROM: the extension of the ROM inside.
    var innerExtension: String? = nil
}

// MARK: - Detector

enum GameDetector {
    static let archiveExtensions: Set<String> = ["zip", "7z", "rar"]

    static let cartridgeExtensions: Set<String> = [
        "nes", "fds", "unf", "sfc", "smc", "n64", "z64", "v64", "gb", "gbc", "gba", "nds",
        "md", "gen", "smd", "sms", "gg", "32x", "pce", "sgx", "a26", "a52", "a78", "lnx",
        "ws", "wsc", "ngp", "ngc", "vb", "col", "int", "min", "pok",
        "a52", "j64", "jag", "vec", "sg", "mx1", "mx2", "d64", "t64", "crt", "sv",
    ]

    /// Finds every game in the given files and folders. Folders are searched
    /// recursively; files MacMan doesn't recognise are left out.
    static func scan(_ urls: [URL]) -> [DetectedGame] {
        let files = expand(urls)

        // Files referenced by a .cue or .gdi belong to that game, not to themselves.
        var claimed = Set<URL>()
        var sheets: [URL: [URL]] = [:]
        for file in files {
            switch file.pathExtension.lowercased() {
            case "cue":
                let tracks = CueSheet.referencedFiles(cue: file)
                sheets[file] = tracks
                claimed.formUnion(tracks.map(\.standardizedFileURL))
            case "gdi":
                let tracks = GDISheet.referencedFiles(gdi: file)
                sheets[file] = tracks
                claimed.formUnion(tracks.map(\.standardizedFileURL))
            default:
                break
            }
        }

        var games: [DetectedGame] = []
        var titles: [WiiUTitle] = []
        for file in files where !claimed.contains(file.standardizedFileURL) {
            if WiiUTitle.isTitleFolder(file) {
                if let title = WiiUTitle.read(file) { titles.append(title) }
            } else if let game = classify(file, sheetTracks: sheets[file]) {
                games.append(game)
            }
        }
        games += wiiUGames(titles)
        return games.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Folder expansion

    static func expand(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        var seen = Set<URL>()
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let walker = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                )
                if WiiUTitle.isTitleFolder(url) {
                    // A Wii U title folder is one game, not a pile of files.
                    if seen.insert(url.standardizedFileURL).inserted { result.append(url) }
                    continue
                }
                while let item = walker?.nextObject() as? URL {
                    let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
                    if values?.isDirectory == true, WiiUTitle.isTitleFolder(item) {
                        walker?.skipDescendants()
                        if seen.insert(item.standardizedFileURL).inserted { result.append(item) }
                        continue
                    }
                    let isFile = values?.isRegularFile ?? false
                    if isFile, seen.insert(item.standardizedFileURL).inserted { result.append(item) }
                }
            } else if seen.insert(url.standardizedFileURL).inserted {
                result.append(url)
            }
        }
        return result
    }

    // MARK: Classification

    private static func classify(_ file: URL, sheetTracks: [URL]?) -> DetectedGame? {
        let ext = file.pathExtension.lowercased()
        let system: GameSystem
        let format: SourceFormat
        var members = [file]

        switch ext {
        case "cue":
            let tracks = (sheetTracks ?? []).filter { FileManager.default.fileExists(atPath: $0.path) }
            guard let first = tracks.first else { return nil }
            members += tracks
            format = .binCue
            // Probe the first data track: PC Engine CD games start with an audio track.
            let data = CueSheet.firstDataTrack(cue: file).flatMap { t in tracks.first { $0 == t } } ?? first
            system = DiscProbe.probeRawTrack(data)
        case "gdi":
            members += (sheetTracks ?? []).filter { FileManager.default.fileExists(atPath: $0.path) }
            format = .gdi
            system = .dreamcast
        case "iso":
            format = .iso
            system = DiscProbe.probeISO(file)
        case "img":
            format = .img
            system = .cdGeneric
        case "bin":
            // A lone .bin is either a CD track without its .cue or a cartridge ROM
            // (Genesis, Atari). Neither can be converted on its own.
            format = .bin
            system = .unknown
        case "wbfs": format = .wbfs; system = .wii
        case "ciso": format = .ciso; system = DiscProbe.nintendoSystem(file, kind: .ciso)
        case "gcz": format = .gcz; system = .nintendoDisc
        case "wia": format = .wia; system = DiscProbe.nintendoSystem(file, kind: .wia)
        case "rvz": format = .rvz; system = DiscProbe.nintendoSystem(file, kind: .wia)
        case "gcm": format = .iso; system = .gamecube
        case "chd":
            format = .chd
            switch CHDHeader.media(of: file) {
            case .cd: system = .cdGeneric
            case .gdrom: system = .dreamcast
            case .dvd: system = .dvdGeneric
            case nil: system = .unknown
            }
        case "cso": format = .cso; system = .psp
        case "zso": format = .zso; system = .psp
        case "ecm": format = .ecm; system = .cdGeneric
        case "wud": format = .wud; system = .wiiU
        case "wux": format = .wux; system = .wiiU
        case "wua": format = .wua; system = .wiiU
        case "nsp": format = .nsp; system = .nintendoSwitch
        case "xci": format = .xci; system = .nintendoSwitch
        case "nsz": format = .nsz; system = .nintendoSwitch
        case "xcz": format = .xcz; system = .nintendoSwitch
        case "3ds", "cia", "cci", "cxi", "3dsx": format = .threeDS; system = .n3ds
        case "zcci", "zcia", "z3dsx", "zcxi": format = .z3ds; system = .n3ds
        default:
            guard cartridgeExtensions.contains(ext) else { return nil }
            format = .cartridge
            system = .cartridge
        }

        let name = file.deletingPathExtension().lastPathComponent
        let disc = DiscName.parse(name)
        return DetectedGame(
            name: name,
            system: system,
            format: format,
            primaryURL: file,
            memberURLs: members,
            totalBytes: members.reduce(0) { $0 + fileSize($1) },
            discNumber: disc?.number,
            discGroup: disc?.group
        )
    }

    /// Wii U title folders grouped per game: a base game with its update and
    /// DLC becomes one row, so they end up in one .wua.
    private static func wiiUGames(_ titles: [WiiUTitle]) -> [DetectedGame] {
        Dictionary(grouping: titles, by: \.titleLow).values.map { group in
            let sorted = group.sorted { $0.titleID < $1.titleID }
            let base = sorted.first { $0.kind == "Game" } ?? sorted[0]
            let name = base.name.map { $0.replacingOccurrences(of: "/", with: "-") } ?? base.folder.lastPathComponent
            var game = DetectedGame(
                name: name, system: .wiiU, format: .wiiUFolder, primaryURL: base.folder,
                memberURLs: sorted.map(\.folder),
                totalBytes: sorted.reduce(0) { $0 + folderSize($1.folder) },
                discNumber: nil, discGroup: nil
            )
            game.wiiUTitles = sorted
            return game
        }
    }

    static func folderSize(_ url: URL) -> Int64 {
        var total: Int64 = 0
        let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        while let item = walker?.nextObject() as? URL {
            let v = try? item.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { total += Int64(v?.fileSize ?? 0) }
        }
        return total
    }

    static func fileSize(_ url: URL) -> Int64 {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return Int64(size)
    }
}

// MARK: - Disc names

enum DiscName {
    private static let pattern = try! NSRegularExpression(
        pattern: #"\s*\((?:disc|disk|cd)\s*(\d+)(?:\s*of\s*\d+)?\)"#,
        options: [.caseInsensitive]
    )

    /// "Final Fantasy VII (USA) (Disc 2)" → (2, "Final Fantasy VII (USA)")
    static func parse(_ name: String) -> (number: Int, group: String)? {
        let range = NSRange(name.startIndex..., in: name)
        guard let match = pattern.firstMatch(in: name, range: range),
              let numberRange = Range(match.range(at: 1), in: name),
              let number = Int(name[numberRange]),
              let whole = Range(match.range, in: name) else { return nil }
        var group = name
        group.removeSubrange(whole)
        return (number, group.trimmingCharacters(in: .whitespaces))
    }
}

// MARK: - Cue and GDI sheets

enum CueSheet {
    /// The track files a .cue sheet points at, resolved next to the sheet.
    static func referencedFiles(cue: URL) -> [URL] {
        guard let text = readText(cue) else { return [] }
        let dir = cue.deletingLastPathComponent()
        var files: [URL] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.uppercased().hasPrefix("FILE ") else { continue }
            let rest = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            let name: String
            if rest.hasPrefix("\""), let end = rest.dropFirst().firstIndex(of: "\"") {
                name = String(rest[rest.index(after: rest.startIndex)..<end])
            } else {
                name = rest.components(separatedBy: " ").first ?? ""
            }
            guard !name.isEmpty else { continue }
            let url = dir.appendingPathComponent(name)
            if !files.contains(url) { files.append(url) }
        }
        return files
    }

    /// The file holding the first non-audio track, if the sheet says which.
    static func firstDataTrack(cue: URL) -> URL? {
        guard let text = readText(cue) else { return nil }
        let dir = cue.deletingLastPathComponent()
        var currentFile: URL?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let upper = line.uppercased()
            if upper.hasPrefix("FILE "), let first = line.firstIndex(of: "\""), let last = line.lastIndex(of: "\""), first < last {
                currentFile = dir.appendingPathComponent(String(line[line.index(after: first)..<last]))
            } else if upper.hasPrefix("TRACK "), !upper.contains("AUDIO"), let file = currentFile {
                return file
            }
        }
        return nil
    }

    static func readText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), data.count < 1_000_000 else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }
}

enum GDISheet {
    /// Track lines look like: `1 0 4 2352 "track01.bin" 0` (quotes optional).
    static func referencedFiles(gdi: URL) -> [URL] {
        guard let text = CueSheet.readText(gdi) else { return [] }
        let dir = gdi.deletingLastPathComponent()
        var files: [URL] = []
        for line in text.components(separatedBy: .newlines).dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            var name: String?
            if let open = trimmed.firstIndex(of: "\""),
               let close = trimmed[trimmed.index(after: open)...].firstIndex(of: "\"") {
                name = String(trimmed[trimmed.index(after: open)..<close])
            } else {
                let parts = trimmed.split(separator: " ", omittingEmptySubsequences: true)
                if parts.count >= 5 { name = String(parts[4]) }
            }
            if let name { files.append(dir.appendingPathComponent(name)) }
        }
        return files
    }
}

// MARK: - Disc probing

/// Reads just enough of a disc image to tell which console it's for.
enum DiscProbe {
    /// How user data sits inside each sector of an image.
    struct Layout {
        let sectorSize: Int
        let dataOffset: Int
        static let iso = Layout(sectorSize: 2048, dataOffset: 0)
        static let mode1 = Layout(sectorSize: 2352, dataOffset: 16)
        static let mode2 = Layout(sectorSize: 2352, dataOffset: 24)
    }

    enum NintendoContainer { case wia, ciso }

    /// GameCube or Wii from a compressed Dolphin image. WIA and RVZ store the
    /// disc type (1 = GameCube, 2 = Wii) right after their 0x48-byte header;
    /// CISO keeps the plain disc header at 0x8000.
    static func nintendoSystem(_ url: URL, kind: NintendoContainer) -> GameSystem {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .nintendoDisc }
        defer { try? handle.close() }
        switch kind {
        case .wia:
            guard let b = read(handle, offset: 0x48, count: 4), b.count == 4 else { return .nintendoDisc }
            switch Int(b[3]) | Int(b[2]) << 8 {
            case 1: return .gamecube
            case 2: return .wii
            default: return .nintendoDisc
            }
        case .ciso:
            guard let h = read(handle, offset: 0x8000, count: 0x20), h.count == 0x20 else { return .nintendoDisc }
            if h[0x18..<0x1C].elementsEqual([0x5D, 0x1C, 0x9E, 0xA3]) { return .wii }
            if h[0x1C..<0x20].elementsEqual([0xC2, 0x33, 0x9F, 0x3D]) { return .gamecube }
            return .nintendoDisc
        }
    }

    /// The six-character game ID (e.g. RMGE01) from an ISO or WBFS, used by
    /// USB Loader GX and Nintendont folder names.
    static func nintendoGameID(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let offset: UInt64 = url.pathExtension.lowercased() == "wbfs" ? 0x200 : 0
        guard let b = read(handle, offset: offset, count: 6), b.count == 6,
              b.allSatisfy({ (0x30...0x5A).contains($0) }) else { return nil }
        return String(decoding: b, as: UTF8.self)
    }

    static func probeISO(_ url: URL) -> GameSystem {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .unknown }
        defer { try? handle.close() }

        if let header = read(handle, offset: 0, count: 0x20), header.count == 0x20 {
            if header[0x18..<0x1C].elementsEqual([0x5D, 0x1C, 0x9E, 0xA3]) { return .wii }
            if header[0x1C..<0x20].elementsEqual([0xC2, 0x33, 0x9F, 0x3D]) { return .gamecube }
        }
        if let xbox = read(handle, offset: 0x10000, count: 20),
           String(decoding: xbox, as: UTF8.self) == "MICROSOFT*XBOX*MEDIA" {
            return .xbox
        }
        return probe(handle, layout: .iso) ?? .cdGeneric
    }

    /// Probe the first track of a BIN/CUE set (raw 2352-byte sectors, or 2048 for
    /// the odd ISO-style track).
    static func probeRawTrack(_ url: URL) -> GameSystem {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .cdGeneric }
        defer { try? handle.close() }

        let layout: Layout
        if let sector = read(handle, offset: 0, count: 16), sector.count == 16,
           sector[0] == 0x00, sector[1..<11].allSatisfy({ $0 == 0xFF }), sector[11] == 0x00 {
            layout = sector[15] == 2 ? .mode2 : .mode1
        } else {
            layout = .iso
        }
        return probe(handle, layout: layout) ?? .cdGeneric
    }

    private static func probe(_ handle: FileHandle, layout: Layout) -> GameSystem? {
        // Sega systems put their signature at the very start of the data track.
        if let boot = sector(handle, lba: 0, layout: layout, count: 16) {
            let text = String(decoding: boot, as: UTF8.self)
            if text.hasPrefix("SEGA SEGASATURN") { return .saturn }
            if text.hasPrefix("SEGADISCSYSTEM") || text.hasPrefix("SEGABOOTDISC") { return .segaCD }
            if text.hasPrefix("SEGA SEGAKATANA") { return .dreamcast }
        }
        // 3DO: an Opera file system label (record type 1, five 0x5A sync bytes, version 1).
        if let label = sector(handle, lba: 0, layout: layout, count: 7), label == [0x01, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x01] {
            return .threeDO
        }
        // PC Engine CD: the boot sector names the system.
        if let boot = sector(handle, lba: 1, layout: layout, count: 2048),
           String(decoding: boot, as: UTF8.self).contains("PC Engine CD-ROM SYSTEM") {
            return .pcEngineCD
        }
        // CD-i: its disc label at sector 16 says "CD-I " instead of ISO 9660's "CD001".
        if let label = sector(handle, lba: 16, layout: layout, count: 6), label.count == 6,
           label[1..<6].elementsEqual(Array("CD-I ".utf8)) {
            return .cdi
        }

        // ISO 9660 primary volume descriptor at sector 16.
        guard let pvd = sector(handle, lba: 16, layout: layout, count: 2048), pvd.count == 2048,
              pvd[1..<6].elementsEqual(Array("CD001".utf8)) else { return nil }
        let systemID = String(decoding: pvd[8..<40], as: UTF8.self).trimmingCharacters(in: .whitespaces)

        if systemID == "PSP GAME" { return .psp }
        if systemID == "PLAYSTATION" {
            let cnf = rootFile(handle, pvd: pvd, layout: layout, named: "SYSTEM.CNF") ?? ""
            return cnf.contains("BOOT2") ? .ps2 : .ps1
        }
        // Neo Geo CD discs boot from IPL.TXT in the root folder.
        if rootFile(handle, pvd: pvd, layout: layout, named: "IPL.TXT") != nil { return .neoGeoCD }
        return nil
    }

    /// The first sector of a file in the root directory (SYSTEM.CNF says PS1 or
    /// PS2; IPL.TXT marks a Neo Geo CD).
    private static func rootFile(_ handle: FileHandle, pvd: [UInt8], layout: Layout, named wanted: String) -> String? {
        // Root directory record lives at byte 156 of the PVD.
        let rootLBA = Int(le32(pvd, 156 + 2))
        let rootSize = min(Int(le32(pvd, 156 + 10)), 2048 * 4)
        var entries: [UInt8] = []
        for i in 0..<max(1, rootSize / 2048) {
            guard let s = sector(handle, lba: rootLBA + i, layout: layout, count: 2048) else { break }
            entries += s
        }

        var pos = 0
        while pos + 33 < entries.count {
            let length = Int(entries[pos])
            if length == 0 {
                pos = (pos / 2048 + 1) * 2048 // records never cross sectors
                continue
            }
            let nameLength = Int(entries[pos + 32])
            if pos + 33 + nameLength <= entries.count {
                let name = String(decoding: entries[(pos + 33)..<(pos + 33 + nameLength)], as: UTF8.self)
                if name.uppercased().hasPrefix(wanted) {
                    let lba = Int(le32(entries, pos + 2))
                    guard let data = sector(handle, lba: lba, layout: layout, count: 2048) else { return nil }
                    return String(decoding: data, as: UTF8.self)
                }
            }
            pos += length
        }
        return nil
    }

    private static func sector(_ handle: FileHandle, lba: Int, layout: Layout, count: Int) -> [UInt8]? {
        let offset = UInt64(lba * layout.sectorSize + layout.dataOffset)
        return read(handle, offset: offset, count: count)
    }

    private static func read(_ handle: FileHandle, offset: UInt64, count: Int) -> [UInt8]? {
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.read(upToCount: count) else { return nil }
        return Array(data)
    }

    private static func le32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        guard at + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }
}

// MARK: - CHD header

/// Reads a CHD's header and first metadata entry to tell what kind of disc it holds.
enum CHDHeader {
    enum Media { case cd, gdrom, dvd }

    static func media(of url: URL) -> Media? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 124).map(Array.init), header.count >= 60,
              header[0..<8].elementsEqual(Array("MComprHD".utf8)) else { return nil }

        let version = be32(header, 12)
        // The metadata offset sits at byte 48 in v5 headers and at 36 in v3/v4.
        let metaOffset: UInt64
        switch version {
        case 5: metaOffset = be64(header, 48)
        case 3, 4: metaOffset = be64(header, 36)
        default: return nil
        }
        guard metaOffset > 0, (try? handle.seek(toOffset: metaOffset)) != nil,
              let entry = try? handle.read(upToCount: 4).map(Array.init), entry.count == 4 else { return nil }

        switch String(decoding: entry, as: UTF8.self) {
        case "CHCD", "CHTR", "CHT2": return .cd
        case "CHGT", "CHGD": return .gdrom
        case "DVD ": return .dvd
        default: return nil
        }
    }

    private static func be32(_ b: [UInt8], _ at: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { ($0 << 8) | UInt32(b[at + $1]) }
    }

    private static func be64(_ b: [UInt8], _ at: Int) -> UInt64 {
        (0..<8).reduce(UInt64(0)) { ($0 << 8) | UInt64(b[at + $1]) }
    }
}

// MARK: - Wii U title folders

/// A decrypted Wii U title folder: `code/`, `content/` and `meta/meta.xml`,
/// the layout Cemu and most dumping tools use.
struct WiiUTitle: Hashable {
    let folder: URL
    /// 16 lowercase hex digits, e.g. 0005000010101a00.
    let titleID: String
    let version: UInt32
    let name: String?

    /// Base game, update and DLC share the last eight digits.
    var titleLow: String { String(titleID.suffix(8)) }
    var kind: String {
        switch titleID.prefix(8) {
        case "0005000e": return "Update"
        case "0005000c": return "DLC"
        default: return "Game"
        }
    }

    /// The folder name Cemu expects inside a .wua: titleId_vVersion.
    var archiveName: String { "\(titleID)_v\(version)" }

    static func isTitleFolder(_ url: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.appendingPathComponent("meta/meta.xml").path)
            && fm.fileExists(atPath: url.appendingPathComponent("code").path, isDirectory: &isDir) && isDir.boolValue
    }

    static func read(_ folder: URL) -> WiiUTitle? {
        guard isTitleFolder(folder),
              let xml = try? String(contentsOf: folder.appendingPathComponent("meta/meta.xml"), encoding: .utf8),
              let tid = tag("title_id", in: xml)?.lowercased(), tid.count == 16 else { return nil }
        let version = UInt32(tag("title_version", in: xml) ?? "0") ?? 0
        let name = tag("longname_en", in: xml)?
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "&#x0A;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespaces)
        return WiiUTitle(folder: folder, titleID: tid, version: version, name: (name?.isEmpty ?? true) ? nil : name)
    }

    private static func tag(_ name: String, in xml: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "<\(name)[^>]*>([^<]*)</\(name)>", options: [.caseInsensitive]),
              let m = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
              let r = Range(m.range(at: 1), in: xml) else { return nil }
        return String(xml[r]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

