import Foundation

/// A format MacMan can turn a game into from the Convert screen.
enum TargetFormat: String, Codable, CaseIterable {
    // Compress
    case chd, rvz, wbfs, cso, zso, nsz, xcz, wux, z3ds, wua
    // Uncompressed / original formats (also used to unpack compressed files)
    case iso, binCue, gdi, nsp, xci, wud
    /// A Z3DS file unpacked back to its original .cci / .cia / .cxi / .3dsx.
    case original3DS

    var label: String {
        switch self {
        case .binCue: return "BIN/CUE"
        case .z3ds: return "Z3DS"
        case .original3DS: return "3DS"
        default: return rawValue.uppercased()
        }
    }

    /// Extension of the main output file (a BIN/CUE set is saved as .cue + .bin).
    var fileExtension: String {
        switch self {
        case .binCue: return "cue"
        default: return rawValue
        }
    }

    /// True for formats that are an uncompressed or original form of a game.
    var isUncompressed: Bool {
        switch self {
        case .iso, .binCue, .gdi, .nsp, .xci, .wud, .original3DS: return true
        default: return false
        }
    }

    /// Short "who is this for" shown in the format menu.
    var purpose: String {
        switch self {
        case .chd, .rvz: return "for emulators"
        case .wbfs: return "for a real Wii"
        case .cso: return "for a real PSP"
        case .zso: return "for a real PS2 (OPL)"
        case .nsz, .xcz, .wux: return "compressed"
        case .z3ds: return "for Azahar"
        case .wua: return "for Cemu"
        case .iso, .binCue, .gdi, .nsp, .xci, .wud, .original3DS: return "uncompressed"
        }
    }

    /// Plain-language explanation for the "What's this?" popover.
    var explanation: String {
        switch self {
        case .chd:
            return "A compressed disc image that emulators read directly. Same game, much less space, and one file instead of a .cue and many .bins."
        case .rvz:
            return "Dolphin's compressed format for GameCube and Wii. About half the size of an ISO and plays exactly the same."
        case .wbfs:
            return "The format USB Loader GX and other loaders on a real Wii read from a USB drive or SD card."
        case .iso:
            return "A plain, uncompressed disc image. Works with nearly every tool, but saves no space."
        case .binCue:
            return "The original CD layout: a .cue sheet plus the disc's data. Works with nearly every tool, but saves no space."
        case .gdi:
            return "The original Dreamcast disc layout: a .gdi file plus its tracks."
        case .cso:
            return "A compressed ISO that a PSP with custom firmware can play directly."
        case .zso:
            return "A compressed ISO that Open PS2 Loader (OPL) can play on a real PS2."
        case .nsz, .xcz:
            return "A losslessly compressed Switch dump. It can be turned back into the original file at any time."
        case .nsp, .xci:
            return "The original, uncompressed Switch dump."
        case .wux:
            return "A compressed Wii U disc image that Cemu can read."
        case .wud:
            return "The original, uncompressed Wii U disc image."
        case .z3ds:
            return "Azahar's compressed 3DS format. Same game, less space, and it plays directly. Works only with decrypted games."
        case .original3DS:
            return "The original, uncompressed 3DS game file."
        case .wua:
            return "Cemu's Wii U archive: the game, its update and its DLC in one compressed file that Cemu plays directly."
        }
    }

    var worksWith: String? {
        switch self {
        case .chd: return "RetroArch, DuckStation, PCSX2, PPSSPP, Flycast"
        case .rvz: return "Dolphin"
        case .wbfs: return "USB Loader GX, WiiFlow"
        case .cso: return "PSP custom firmware, PPSSPP"
        case .zso: return "Open PS2 Loader"
        case .nsz, .xcz: return "Switch installers that read NSZ"
        case .wux: return "Cemu"
        case .z3ds: return "Azahar 2123 and newer"
        case .wua: return "Cemu 2.0 and newer"
        default: return nil
        }
    }
}

enum FormatCatalog {
    /// Every format a game can become. The first entry is the default, except for
    /// files already in their best format (see `keepsByDefault`).
    static func options(for game: DetectedGame) -> [TargetFormat] {
        switch (game.system, game.format) {
        case (.ps1, .binCue), (.ps1, .iso),
             (.saturn, .binCue), (.saturn, .iso),
             (.segaCD, .binCue), (.segaCD, .iso),
             (.cdGeneric, .binCue), (.cdGeneric, .iso),
             (.dreamcast, .gdi), (.dreamcast, .binCue),
             (.neoGeoCD, .binCue), (.neoGeoCD, .iso), (.threeDO, .binCue), (.threeDO, .iso),
             (.pcEngineCD, .binCue), (.cdi, .binCue), (.cdi, .iso):
            return [.chd]
        case (.ps2, .iso):
            return [.chd, .zso]
        case (.ps2, .binCue):
            return [.chd]
        case (.psp, .iso):
            return [.chd, .cso]
        case (.gamecube, .iso):
            return [.rvz]
        case (.wii, .iso):
            return [.rvz, .wbfs]
        case (.wii, .wbfs):
            return [.rvz, .iso]
        case (_, .gcz), (_, .wia), (_, .ciso):
            return [.rvz, .iso]
        case (.nintendoSwitch, .nsp):
            return [.nsz]
        case (.nintendoSwitch, .xci):
            return [.xcz]
        case (.wiiU, .wud):
            return [.wux]
        case (.n3ds, .threeDS):
            return [.z3ds]
        case (.wiiU, .wiiUFolder):
            return [.wua]

        // Already compressed: keep by default, but unpacking is on offer.
        case (.dreamcast, .chd):
            return [.gdi]
        case (.dvdGeneric, .chd):
            return [.iso]
        case (_, .chd):
            return [.binCue]
        case (_, .rvz):
            return [.iso]
        case (_, .cso), (_, .zso):
            return [.iso]
        case (_, .nsz):
            return [.nsp]
        case (_, .xcz):
            return [.xci]
        case (_, .wux):
            return [.wud]
        case (_, .z3ds):
            return [.original3DS]
        default:
            return []
        }
    }

    /// Files already in their best format: the row defaults to "Keep", and the
    /// menu still offers the other formats.
    static func keepsByDefault(_ game: DetectedGame) -> Bool {
        switch game.format {
        case .chd, .rvz, .cso, .zso, .nsz, .xcz, .wux, .z3ds: return true
        default: return false
        }
    }

    /// Extension of the output file. Z3DS keeps track of what the original was.
    static func outputExtension(_ target: TargetFormat, for game: DetectedGame) -> String {
        switch target {
        case .z3ds:
            return Z3DS.kind(of: game.primaryURL)?.compressedExtension ?? "zcci"
        case .original3DS:
            return Z3DS.header(of: game.primaryURL)?.kind.plainExtension ?? "cci"
        default:
            return target.fileExtension
        }
    }

    /// A reason a game can't be converted that only reading the file reveals
    /// (an encrypted 3DS dump). Checked once when the game is added.
    static func fileProblem(_ game: DetectedGame) -> String? {
        guard game.format == .threeDS else { return nil }
        guard let kind = Z3DS.kind(of: game.primaryURL) else {
            return "This doesn't look like a 3DS game file"
        }
        if Z3DS.isEncrypted(game.primaryURL, kind: kind) {
            return "Encrypted. Compressing needs a decrypted 3DS game"
        }
        return nil
    }

    /// The tool that does the job. Unpacking uses the tool that understands the source.
    static func toolID(_ target: TargetFormat, from game: DetectedGame) -> String {
        switch target {
        case .chd, .binCue, .gdi: return "chdman"
        case .rvz: return "dolphin-tool"
        case .wbfs: return "wit"
        case .cso, .zso: return "maxcso"
        case .nsz, .xcz, .nsp, .xci: return "nsz"
        case .wux, .wud: return "jwudtool"
        case .z3ds, .original3DS, .wua: return "builtin"
        case .iso:
            switch game.format {
            case .chd: return "chdman"
            case .cso, .zso: return "maxcso"
            default: return "dolphin-tool"
            }
        }
    }

    /// Why a game has no conversion at all, in one plain line.
    static func reasonNotConvertible(_ game: DetectedGame) -> String {
        switch game.format {
        case .wua:
            return "Already in the best format"
        case .cartridge:
            return "Cartridge games are already small. Nothing to do"
        case .bin:
            return "Drop this together with its .cue file"
        case .ecm:
            return "Use Advanced tools › ECM to unpack this first"
        case .img:
            return "Use Advanced tools › CHD for .img files"
        case .chd:
            return "Couldn't read this CHD's header"
        default:
            if game.system == .xbox { return "Xbox games are supported in a later update" }
            return "MacMan can't convert this yet"
        }
    }

    // MARK: Remembered picks

    private static func prefKey(_ system: GameSystem) -> String { "targetPick.\(system.rawValue)" }

    /// The target to start with: nil ("keep") for files already in their best
    /// format; otherwise the user's last pick for this system, else the default.
    static func preferredTarget(for game: DetectedGame) -> TargetFormat? {
        if keepsByDefault(game) { return nil }
        let options = options(for: game)
        if let raw = UserDefaults.standard.string(forKey: prefKey(game.system)),
           let saved = TargetFormat(rawValue: raw), options.contains(saved) {
            return saved
        }
        return options.first
    }

    /// Picks are remembered for compressing only. Unpacking is always a deliberate
    /// choice, so it is never applied to the next drop automatically.
    static func remember(_ target: TargetFormat, for game: DetectedGame) {
        guard !keepsByDefault(game) else { return }
        UserDefaults.standard.set(target.rawValue, forKey: prefKey(game.system))
    }

    // MARK: Estimates

    /// Rough output size as a fraction of the input. Good enough to set
    /// expectations; the real number replaces it once the file is written.
    static func estimatedRatio(_ target: TargetFormat, game: DetectedGame) -> Double {
        switch target {
        case .chd:
            switch game.system {
            case .ps2, .psp: return 0.75
            case .dreamcast: return 0.45
            default: return 0.55
            }
        case .rvz:
            switch game.format {
            case .wbfs, .gcz, .wia, .ciso: return 0.8
            default: return game.system == .gamecube ? 0.6 : 0.5
            }
        case .wbfs: return 0.55
        case .cso: return 0.8
        case .zso: return 0.85
        case .nsz, .xcz: return 0.75
        case .wux: return 0.45
        case .z3ds: return 0.65
        case .original3DS: return 1.5
        case .wua: return 0.65
        case .iso:
            switch game.format {
            case .chd: return 1.4
            case .cso, .zso: return 1.25
            case .wbfs: return 1.6
            default: return 2.0
            }
        case .binCue, .gdi: return 1.8
        case .nsp, .xci: return 1.35
        case .wud: return 2.2
        }
    }

    static func savingPhrase(ratio: Double) -> String {
        if ratio >= 1.05 { return "larger, uncompressed" }
        if ratio >= 0.95 { return "about the same size" }
        if ratio <= 0.55 && ratio >= 0.45 { return "about half the size" }
        let saved = Int(((1 - ratio) * 10).rounded()) * 10
        return "about \(max(saved, 10))% smaller"
    }
}

// MARK: - Byte formatting

enum Bytes {
    static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
