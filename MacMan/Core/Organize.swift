import Foundation

// MARK: - Platforms

/// The console a game belongs in, as frontends name their folders.
enum Platform: String, CaseIterable, Codable {
    case psx, ps2, psp, saturn, segacd, dreamcast, gamecube, wii, wiiu, n3ds, nswitch
    case nes, fds, snes, n64, gb, gbc, gba, nds
    case genesis, mastersystem, gamegear, sega32x, pcengine
    case atari2600, atari7800, lynx, wonderswan, wonderswancolor, ngp, ngpc, virtualboy, colecovision, pokemini
    case unknown

    var displayName: String {
        switch self {
        case .psx: return "PlayStation"
        case .ps2: return "PlayStation 2"
        case .psp: return "PSP"
        case .saturn: return "Saturn"
        case .segacd: return "Sega CD"
        case .dreamcast: return "Dreamcast"
        case .gamecube: return "GameCube"
        case .wii: return "Wii"
        case .wiiu: return "Wii U"
        case .n3ds: return "3DS"
        case .nswitch: return "Switch"
        case .nes: return "NES"
        case .fds: return "Famicom Disk System"
        case .snes: return "SNES"
        case .n64: return "Nintendo 64"
        case .gb: return "Game Boy"
        case .gbc: return "Game Boy Color"
        case .gba: return "Game Boy Advance"
        case .nds: return "Nintendo DS"
        case .genesis: return "Genesis / Mega Drive"
        case .mastersystem: return "Master System"
        case .gamegear: return "Game Gear"
        case .sega32x: return "32X"
        case .pcengine: return "PC Engine / TurboGrafx-16"
        case .atari2600: return "Atari 2600"
        case .atari7800: return "Atari 7800"
        case .lynx: return "Atari Lynx"
        case .wonderswan: return "WonderSwan"
        case .wonderswancolor: return "WonderSwan Color"
        case .ngp: return "Neo Geo Pocket"
        case .ngpc: return "Neo Geo Pocket Color"
        case .virtualboy: return "Virtual Boy"
        case .colecovision: return "ColecoVision"
        case .pokemini: return "Pokémon mini"
        case .unknown: return "Unsorted"
        }
    }

    /// No-Intro / Redump style name, used by RetroArch-style and plain layouts.
    var fullName: String {
        switch self {
        case .psx: return "Sony - PlayStation"
        case .ps2: return "Sony - PlayStation 2"
        case .psp: return "Sony - PlayStation Portable"
        case .saturn: return "Sega - Saturn"
        case .segacd: return "Sega - Mega-CD - Sega CD"
        case .dreamcast: return "Sega - Dreamcast"
        case .gamecube: return "Nintendo - GameCube"
        case .wii: return "Nintendo - Wii"
        case .wiiu: return "Nintendo - Wii U"
        case .n3ds: return "Nintendo - Nintendo 3DS"
        case .nswitch: return "Nintendo - Nintendo Switch"
        case .nes: return "Nintendo - Nintendo Entertainment System"
        case .fds: return "Nintendo - Family Computer Disk System"
        case .snes: return "Nintendo - Super Nintendo Entertainment System"
        case .n64: return "Nintendo - Nintendo 64"
        case .gb: return "Nintendo - Game Boy"
        case .gbc: return "Nintendo - Game Boy Color"
        case .gba: return "Nintendo - Game Boy Advance"
        case .nds: return "Nintendo - Nintendo DS"
        case .genesis: return "Sega - Mega Drive - Genesis"
        case .mastersystem: return "Sega - Master System - Mark III"
        case .gamegear: return "Sega - Game Gear"
        case .sega32x: return "Sega - 32X"
        case .pcengine: return "NEC - PC Engine - TurboGrafx 16"
        case .atari2600: return "Atari - 2600"
        case .atari7800: return "Atari - 7800"
        case .lynx: return "Atari - Lynx"
        case .wonderswan: return "Bandai - WonderSwan"
        case .wonderswancolor: return "Bandai - WonderSwan Color"
        case .ngp: return "SNK - Neo Geo Pocket"
        case .ngpc: return "SNK - Neo Geo Pocket Color"
        case .virtualboy: return "Nintendo - Virtual Boy"
        case .colecovision: return "Coleco - ColecoVision"
        case .pokemini: return "Nintendo - Pokemon Mini"
        case .unknown: return "Unsorted"
        }
    }

    var usesPlaylists: Bool { [.psx, .ps2, .saturn, .segacd, .dreamcast, .pcengine].contains(self) }

    private static let byExtension: [String: Platform] = [
        "nes": .nes, "unf": .nes, "fds": .fds, "sfc": .snes, "smc": .snes, "n64": .n64, "z64": .n64, "v64": .n64,
        "gb": .gb, "gbc": .gbc, "gba": .gba, "nds": .nds, "md": .genesis, "gen": .genesis, "smd": .genesis,
        "sms": .mastersystem, "gg": .gamegear, "32x": .sega32x, "pce": .pcengine, "sgx": .pcengine,
        "a26": .atari2600, "a78": .atari7800, "lnx": .lynx, "ws": .wonderswan, "wsc": .wonderswancolor,
        "ngp": .ngp, "ngc": .ngpc, "vb": .virtualboy, "col": .colecovision, "min": .pokemini,
    ]

    /// Platform from detection, with the matching DAT's name as a fallback for
    /// files MacMan can't look inside (a CHD only says "CD").
    static func of(_ game: DetectedGame, datName: String? = nil) -> Platform {
        switch game.system {
        case .ps1: return .psx
        case .ps2: return .ps2
        case .psp: return .psp
        case .saturn: return .saturn
        case .segaCD: return .segacd
        case .dreamcast: return .dreamcast
        case .gamecube: return .gamecube
        case .wii: return .wii
        case .wiiU: return .wiiu
        case .n3ds: return .n3ds
        case .nintendoSwitch: return .nswitch
        case .cartridge:
            return byExtension[(game.innerExtension ?? game.primaryURL.pathExtension).lowercased()] ?? .unknown
        default:
            if let datName { return fromDATName(datName) }
            return fromFolderHint(game.primaryURL)
        }
    }

    private static let folderAliases: [String: Platform] = [
        "psx": .psx, "ps1": .psx, "psone": .psx, "playstation": .psx, "ps2": .ps2, "playstation 2": .ps2,
        "psp": .psp, "saturn": .saturn, "segacd": .segacd, "sega cd": .segacd, "megacd": .segacd, "mega cd": .segacd,
        "dc": .dreamcast, "dreamcast": .dreamcast, "gc": .gamecube, "ngc": .gamecube, "gamecube": .gamecube,
        "wii": .wii, "wiiu": .wiiu, "wii u": .wiiu, "3ds": .n3ds, "n3ds": .n3ds, "switch": .nswitch,
        "pce": .pcengine, "pcenginecd": .pcengine, "pce-cd": .pcengine, "tg16": .pcengine, "turbografx": .pcengine,
    ]

    /// A CHD only says "CD": the folder it sits in ("PS2", "psx",
    /// "Sony - PlayStation 2") usually says which system it is.
    static func fromFolderHint(_ url: URL) -> Platform {
        var dir = url.deletingLastPathComponent()
        for _ in 0..<2 {
            let name = dir.lastPathComponent.lowercased()
            if let hit = folderAliases[name] { return hit }
            let fromName = fromDATName(name)
            if fromName != .unknown { return fromName }
            dir = dir.deletingLastPathComponent()
        }
        return .unknown
    }

    static func fromDATName(_ name: String) -> Platform {
        let n = name.lowercased()
        let rules: [(String, Platform)] = [
            ("playstation portable", .psp), ("playstation 2", .ps2), ("playstation", .psx),
            ("saturn", .saturn), ("mega-cd", .segacd), ("mega cd", .segacd), ("sega cd", .segacd), ("dreamcast", .dreamcast),
            ("gamecube", .gamecube), ("wii u", .wiiu), ("wii", .wii), ("3ds", .n3ds), ("switch", .nswitch),
            ("disk system", .fds), ("super nintendo", .snes), ("nintendo 64", .n64),
            ("game boy advance", .gba), ("game boy color", .gbc), ("game boy", .gb), ("nintendo ds", .nds),
            ("nintendo entertainment system", .nes), ("mega drive", .genesis), ("genesis", .genesis),
            ("master system", .mastersystem), ("game gear", .gamegear), ("32x", .sega32x),
            ("pc engine", .pcengine), ("turbografx", .pcengine), ("2600", .atari2600), ("7800", .atari7800),
            ("lynx", .lynx), ("wonderswan color", .wonderswancolor), ("wonderswan", .wonderswan),
            ("neo geo pocket color", .ngpc), ("neo geo pocket", .ngp), ("virtual boy", .virtualboy),
            ("colecovision", .colecovision), ("pokemon mini", .pokemini),
        ]
        return rules.first { n.contains($0.0) }?.1 ?? .unknown
    }
}

// MARK: - Layouts

/// Where a frontend or device expects games, and which formats it wants.
enum OrganizeLayout: String, CaseIterable, Identifiable, Codable {
    case esde, emudeck, retrodeck, batocera, rocknix, retroarch, mister, pocket, onion, spruce, minui
    case usbLoaderGX, opl, plain

    var id: String { rawValue }

    var title: String {
        switch self {
        case .esde: return "ES-DE"
        case .emudeck: return "EmuDeck (Steam Deck)"
        case .retrodeck: return "RetroDECK (Steam Deck)"
        case .batocera: return "Batocera"
        case .rocknix: return "ROCKNIX / Knulli"
        case .retroarch: return "RetroArch playlists"
        case .mister: return "MiSTer"
        case .pocket: return "Analogue Pocket"
        case .onion: return "Onion OS (Miyoo Mini)"
        case .spruce: return "spruce (Miyoo A30)"
        case .minui: return "MinUI"
        case .usbLoaderGX: return "Modded Wii (USB Loader GX / Nintendont)"
        case .opl: return "PS2 with Open PS2 Loader"
        case .plain: return "Folders by system"
        }
    }

    var detail: String {
        switch self {
        case .esde: return "ROMs/psx, ROMs/snes …"
        case .emudeck: return "Emulation/roms/psx …"
        case .retrodeck: return "retrodeck/roms/psx …"
        case .batocera, .rocknix: return "roms/psx, roms/megadrive …"
        case .retroarch, .plain: return "Sony - PlayStation, Nintendo - Game Boy …"
        case .mister: return "games/PSX, games/SNES …"
        case .pocket: return "Assets/gb/common …"
        case .onion, .spruce: return "Roms/PS, Roms/SFC …"
        case .minui: return "Roms/Sony PlayStation (PS) …"
        case .usbLoaderGX: return "wbfs/Title [ID]/ID.wbfs, games/Title [ID]/game.iso"
        case .opl: return "DVD/Title.zso, CD/Title.zso"
        }
    }

    /// Top folder inside the destination.
    var root: String {
        switch self {
        case .esde: return "ROMs"
        case .emudeck: return "Emulation/roms"
        case .retrodeck: return "retrodeck/roms"
        case .batocera, .rocknix: return "roms"
        case .retroarch, .plain, .usbLoaderGX, .opl: return ""
        case .mister: return "games"
        case .pocket: return "Assets"
        case .onion, .spruce, .minui: return "Roms"
        }
    }

    /// True for real consoles: they need console formats rather than emulator ones.
    var isRealHardware: Bool { self == .usbLoaderGX || self == .opl }

    private static let esNames: [Platform: String] = [
        .psx: "psx", .ps2: "ps2", .psp: "psp", .saturn: "saturn", .segacd: "segacd", .dreamcast: "dreamcast",
        .gamecube: "gc", .wii: "wii", .wiiu: "wiiu", .n3ds: "n3ds", .nswitch: "switch", .nes: "nes", .fds: "fds",
        .snes: "snes", .n64: "n64", .gb: "gb", .gbc: "gbc", .gba: "gba", .nds: "nds", .genesis: "genesis",
        .mastersystem: "mastersystem", .gamegear: "gamegear", .sega32x: "sega32x", .pcengine: "pcengine",
        .atari2600: "atari2600", .atari7800: "atari7800", .lynx: "atarilynx", .wonderswan: "wonderswan",
        .wonderswancolor: "wonderswancolor", .ngp: "ngp", .ngpc: "ngpc", .virtualboy: "virtualboy",
        .colecovision: "colecovision", .pokemini: "pokemini",
    ]
    private static let batoceraNames: [Platform: String] = [
        .psx: "psx", .ps2: "ps2", .psp: "psp", .saturn: "saturn", .segacd: "segacd", .dreamcast: "dreamcast",
        .gamecube: "gamecube", .wii: "wii", .wiiu: "wiiu", .n3ds: "3ds", .nswitch: "switch", .nes: "nes", .fds: "fds",
        .snes: "snes", .n64: "n64", .gb: "gb", .gbc: "gbc", .gba: "gba", .nds: "nds", .genesis: "megadrive",
        .mastersystem: "mastersystem", .gamegear: "gamegear", .sega32x: "sega32x", .pcengine: "pcengine",
        .atari2600: "atari2600", .atari7800: "atari7800", .lynx: "lynx", .wonderswan: "wswan",
        .wonderswancolor: "wswanc", .ngp: "ngp", .ngpc: "ngpc", .virtualboy: "virtualboy",
        .colecovision: "colecovision", .pokemini: "pokemini",
    ]
    private static let misterNames: [Platform: String] = [
        .psx: "PSX", .saturn: "Saturn", .segacd: "MegaCD", .nes: "NES", .fds: "NES", .snes: "SNES", .n64: "N64",
        .gb: "GAMEBOY", .gbc: "GAMEBOY", .gba: "GBA", .genesis: "Genesis", .mastersystem: "SMS", .gamegear: "SMS",
        .sega32x: "S32X", .pcengine: "TGFX16", .atari2600: "ATARI7800", .atari7800: "ATARI7800", .lynx: "AtariLynx",
        .wonderswan: "WonderSwan", .wonderswancolor: "WonderSwan", .ngp: "NeoGeoPocket", .ngpc: "NeoGeoPocket",
        .colecovision: "Coleco", .pokemini: "PokemonMini",
    ]
    private static let pocketNames: [Platform: String] = [
        .gb: "gb", .gbc: "gbc", .gba: "gba", .nes: "nes", .snes: "snes", .genesis: "genesis", .mastersystem: "sms",
        .gamegear: "gg", .pcengine: "pce", .ngp: "ngp", .ngpc: "ngp", .lynx: "lynx", .wonderswan: "wonderswan",
        .wonderswancolor: "wonderswan", .atari2600: "2600", .atari7800: "7800", .colecovision: "coleco",
        .pokemini: "poke_mini",
    ]
    private static let onionNames: [Platform: String] = [
        .psx: "PS", .gb: "GB", .gbc: "GBC", .gba: "GBA", .nes: "FC", .fds: "FDS", .snes: "SFC", .genesis: "MD",
        .mastersystem: "MS", .gamegear: "GG", .sega32x: "THIRTYTWOX", .segacd: "SEGACD", .pcengine: "PCE",
        .atari2600: "ATARI", .atari7800: "SEVENTYEIGHTHUNDRED", .lynx: "LYNX", .wonderswan: "WS",
        .wonderswancolor: "WS", .ngp: "NGP", .ngpc: "NGP", .virtualboy: "VB", .colecovision: "COLECO",
        .pokemini: "POKE", .n64: "N64", .nds: "NDS", .psp: "PSP",
    ]
    private static let minuiNames: [Platform: String] = [
        .psx: "Sony PlayStation (PS)", .gb: "Game Boy (GB)", .gbc: "Game Boy Color (GBC)",
        .gba: "Game Boy Advance (GBA)", .nes: "Nintendo Entertainment System (FC)",
        .snes: "Super Nintendo Entertainment System (SFC)", .genesis: "Sega Genesis (MD)",
        .mastersystem: "Sega Master System (SMS)", .gamegear: "Sega Game Gear (GG)", .pcengine: "TurboGrafx-16 (PCE)",
        .virtualboy: "Virtual Boy (VB)", .pokemini: "Pokémon mini (PKM)",
    ]

    /// Folder for a platform, or nil when this device can't play it.
    func folder(for platform: Platform) -> String? {
        switch self {
        case .esde, .emudeck, .retrodeck: return Self.esNames[platform] ?? (platform == .unknown ? "unsorted" : nil)
        case .batocera, .rocknix: return Self.batoceraNames[platform]
        case .retroarch, .plain: return platform.fullName
        case .mister: return Self.misterNames[platform]
        case .pocket: return Self.pocketNames[platform].map { "\($0)/common" }
        case .onion, .spruce: return Self.onionNames[platform]
        case .minui: return Self.minuiNames[platform]
        case .usbLoaderGX:
            switch platform {
            case .wii: return "wbfs"
            case .gamecube: return "games"
            default: return nil
            }
        case .opl: return platform == .ps2 ? "DVD" : nil
        }
    }

    /// The format this layout wants for a platform; nil means "the usual best
    /// format for emulators" (MacMan's default).
    func preferredTarget(for platform: Platform) -> TargetFormat? {
        switch self {
        case .usbLoaderGX: return platform == .wii ? .wbfs : platform == .gamecube ? .iso : nil
        case .opl: return platform == .ps2 ? .zso : nil
        default: return nil
        }
    }
}

// MARK: - Names and 1G1R

/// What No-Intro / Redump style names say about a release.
struct ReleaseName {
    let title: String
    let regions: [String]
    let revision: Int
    let isPrerelease: Bool
    let isUnlicensed: Bool

    private static let knownRegions: Set<String> = [
        "USA", "Europe", "Japan", "World", "Asia", "Korea", "China", "Taiwan", "Hong Kong", "Australia", "Brazil",
        "Canada", "France", "Germany", "Italy", "Spain", "UK", "Netherlands", "Sweden", "Russia", "Scandinavia",
        "Latin America", "Mexico", "Poland", "Portugal", "Greece", "Denmark", "Finland", "Norway",
    ]
    private static let prerelease = ["beta", "proto", "demo", "sample", "kiosk", "preview", "promo", "debug", "alpha"]

    init(_ name: String) {
        let groups = Self.groups(in: name)
        var regions: [String] = []
        var revision = 0
        var pre = false
        var unl = false
        for g in groups {
            let parts = g.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if regions.isEmpty, !parts.isEmpty, parts.allSatisfy({ Self.knownRegions.contains($0) }) { regions = parts }
            let lower = g.lowercased()
            if lower.hasPrefix("rev ") { revision = Int(lower.dropFirst(4).trimmingCharacters(in: .whitespaces)) ?? 1 }
            if Self.prerelease.contains(where: { lower == $0 || lower.hasPrefix($0 + " ") }) { pre = true }
            if lower == "unl" || lower == "pirate" || lower == "aftermarket" { unl = true }
        }
        let cut = name.firstIndex(where: { $0 == "(" || $0 == "[" }) ?? name.endIndex
        title = String(name[..<cut]).trimmingCharacters(in: .whitespaces)
        self.regions = regions
        self.revision = revision
        self.isPrerelease = pre
        self.isUnlicensed = unl
    }

    private static func groups(in name: String) -> [String] {
        var out: [String] = []
        var depth = 0, current = ""
        for ch in name {
            if ch == "(" || ch == "[" {
                depth += 1
                if depth == 1 { current = ""; continue }
            }
            if ch == ")" || ch == "]" {
                depth -= 1
                if depth == 0 { out.append(current); continue }
            }
            if depth > 0 { current.append(ch) }
        }
        return out
    }

    /// Lower is better: position of the best region in the priority list.
    func regionRank(_ priority: [String]) -> Int {
        let ranks = regions.compactMap { r -> Int? in
            if let i = priority.firstIndex(of: r) { return i }
            return r == "World" ? priority.firstIndex(of: "USA") : nil
        }
        return ranks.min() ?? priority.count
    }
}

// MARK: - Options and plan

struct OrganizeOptions: Codable, Equatable {
    var layout: OrganizeLayout = .esde
    var regionPriority: [String] = ["USA", "World", "Europe", "Japan"]
    var oneGamePerTitle = true
    var skipPrerelease = true
    var skipUnlicensed = false
    var letterFolders = false
    var convert = true
    var compression: CompressionLevel = .standard
}

extension CompressionLevel: Codable {}

struct OrganizeItem: Identifiable {
    enum Action: Equatable {
        case convert(TargetFormat)
        case copy
        case skip(String)
    }

    let id = UUID()
    let game: DetectedGame
    let platform: Platform
    var action: Action
    /// Main output file (or folder for multi-file copies).
    var destination: URL?
    var estimatedBytes: Int64
    var status: ConvertItem.Status = .ready
    var outputBytes: Int64?
}

enum OrganizePlanner {
    /// Builds the plan: what happens to each game. Touches nothing.
    static func plan(games: [DetectedGame], destination: URL, options: OrganizeOptions,
                     fat32: Bool) -> [OrganizeItem] {
        let layout = options.layout
        let base = layout.root.isEmpty ? destination : destination.appendingPathComponent(layout.root, isDirectory: true)

        // One copy per game: keep the best-ranked release of each title (all its discs).
        var keep = Set<UUID>()
        var skipReason: [UUID: String] = [:]
        let groups = Dictionary(grouping: games) { g -> String in
            "\(Platform.of(g).rawValue)|\(ReleaseName(g.discGroup ?? g.name).title.lowercased())"
        }
        for (_, group) in groups {
            var candidates = group
            if options.skipPrerelease {
                for g in candidates where ReleaseName(g.discGroup ?? g.name).isPrerelease { skipReason[g.id] = "Beta, demo or prototype" }
                candidates.removeAll { skipReason[$0.id] != nil }
            }
            if options.skipUnlicensed {
                for g in candidates where ReleaseName(g.discGroup ?? g.name).isUnlicensed { skipReason[g.id] = "Unlicensed" }
                candidates.removeAll { skipReason[$0.id] != nil }
            }
            guard options.oneGamePerTitle else { candidates.forEach { keep.insert($0.id) }; continue }

            // Releases are sets of discs sharing a disc group (or a single file).
            let releases = Dictionary(grouping: candidates) { $0.discGroup ?? $0.name }
            let ranked = releases.sorted { a, b in
                let ra = ReleaseName(a.key), rb = ReleaseName(b.key)
                let (xa, xb) = (ra.regionRank(options.regionPriority), rb.regionRank(options.regionPriority))
                if xa != xb { return xa < xb }
                if ra.revision != rb.revision { return ra.revision > rb.revision }
                return a.key < b.key
            }
            guard let best = ranked.first else { continue }
            best.value.forEach { keep.insert($0.id) }
            for other in ranked.dropFirst() {
                for g in other.value { skipReason[g.id] = "Another version is kept (\(best.key))" }
            }
        }

        return games.map { game in
            let platform = Platform.of(game)
            let rawSize = game.totalBytes
            if let why = skipReason[game.id], !keep.contains(game.id) {
                return OrganizeItem(game: game, platform: platform, action: .skip(why), destination: nil, estimatedBytes: 0)
            }
            guard let folder = layout.folder(for: platform) else {
                let why = platform == .unknown ? "Couldn't tell which system this is" : "\(layout.title) can't play \(platform.displayName) games"
                return OrganizeItem(game: game, platform: platform, action: .skip(why), destination: nil, estimatedBytes: 0)
            }

            // Format: the layout's console format, else the usual best one (if converting).
            var action: OrganizeItem.Action = .copy
            let options_ = FormatCatalog.options(for: game)
            if let wanted = layout.preferredTarget(for: platform) {
                if game.format.rawValue == wanted.rawValue { action = .copy }
                else if options_.contains(wanted) { action = .convert(wanted) }
                else if wanted == .iso, FormatCatalog.keepsByDefault(game) || game.format == .wbfs { action = .convert(.iso) }
                else { action = .copy }
            } else if options.convert, !FormatCatalog.keepsByDefault(game), let best = options_.first {
                action = .convert(best)
            }
            if game.format == .wiiUFolder, case .copy = action { action = .convert(.wua) }

            // Destination path.
            var dir = base.appendingPathComponent(folder, isDirectory: true)
            let name = game.name.replacingOccurrences(of: "/", with: "-")
            if options.letterFolders && !layout.isRealHardware {
                let first = ReleaseName(name).title.uppercased().first.map(String.init) ?? "#"
                dir = dir.appendingPathComponent(first.rangeOfCharacter(from: .letters) != nil ? first : "#", isDirectory: true)
            }
            let ext: String
            switch action {
            case .convert(let t): ext = FormatCatalog.outputExtension(t, for: game)
            default: ext = game.primaryURL.pathExtension.lowercased() == "v64" || game.primaryURL.pathExtension.lowercased() == "n64"
                ? "z64" : game.primaryURL.pathExtension
            }
            var fileName = name + (ext.isEmpty ? "" : ".\(ext)")
            if layout == .usbLoaderGX, let id = DiscProbe.nintendoGameID(game.primaryURL) {
                dir = dir.appendingPathComponent("\(ReleaseName(name).title) [\(id)]", isDirectory: true)
                fileName = platform == .wii ? "\(id).wbfs" : "game.iso"
            }
            let estimate: Int64
            if case .convert(let t) = action {
                estimate = Int64(Double(rawSize) * FormatCatalog.estimatedRatio(t, game: game))
            } else {
                estimate = rawSize
            }
            if fat32 && estimate > 4_294_967_295 && !(layout == .usbLoaderGX && platform == .wii) {
                return OrganizeItem(game: game, platform: platform, action: .skip("Over 4 GB, too big for this FAT32 drive"),
                                    destination: nil, estimatedBytes: 0)
            }
            return OrganizeItem(game: game, platform: platform, action: action,
                                destination: dir.appendingPathComponent(fileName), estimatedBytes: estimate)
        }
        .sorted { ($0.platform.displayName, $0.game.name) < ($1.platform.displayName, $1.game.name) }
    }
}

// MARK: - Destination drives

struct DestinationDrive: Identifiable, Hashable {
    let id: URL
    let name: String
    let freeBytes: Int64
    let isFAT32: Bool
    let isRemovable: Bool

    /// Mounted SD cards and USB drives, offered as one-click destinations.
    static func removable() -> [DestinationDrive] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey,
                                      .volumeIsInternalKey, .volumeAvailableCapacityKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.volumeIsRemovable == true || v.volumeIsEjectable == true || v.volumeIsInternal == false,
                  url.path != "/" else { return nil }
            return DestinationDrive(id: url, name: v.volumeName ?? url.lastPathComponent,
                                    freeBytes: Int64(v.volumeAvailableCapacity ?? 0), isFAT32: isFAT32(url), isRemovable: true)
        }
    }

    static func isFAT32(_ url: URL) -> Bool {
        var stats = statfs()
        guard statfs(url.path, &stats) == 0 else { return false }
        let type = withUnsafePointer(to: &stats.f_fstypename) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
        }
        return type == "msdos"
    }

    static func freeSpace(_ url: URL) -> Int64 {
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}
