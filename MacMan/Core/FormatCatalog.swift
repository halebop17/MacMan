import Foundation

/// A format MacMan can convert a game into from the Convert screen.
enum TargetFormat: String, Codable, CaseIterable {
    case chd, rvz, wbfs, iso, cso, zso, nsz, xcz, wux

    var label: String { rawValue.uppercased() }
    var fileExtension: String { rawValue }

    /// The tool that writes this format (a `ManagedTool` id).
    var toolID: String {
        switch self {
        case .chd: return "chdman"
        case .rvz, .iso: return "dolphin-tool"
        case .wbfs: return "wit"
        case .cso, .zso: return "maxcso"
        case .nsz, .xcz: return "nsz"
        case .wux: return "jwudtool"
        }
    }

    /// Short "who is this for" shown in the format menu.
    var purpose: String {
        switch self {
        case .chd: return "for emulators"
        case .rvz: return "for emulators"
        case .wbfs: return "for a real Wii"
        case .iso: return "uncompressed"
        case .cso: return "for a real PSP"
        case .zso: return "for a real PS2 (OPL)"
        case .nsz, .xcz: return "compressed"
        case .wux: return "compressed"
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
            return "A plain, uncompressed disc image. Works everywhere, but saves no space."
        case .cso:
            return "A compressed ISO that a PSP with custom firmware can play directly."
        case .zso:
            return "A compressed ISO that Open PS2 Loader (OPL) can play on a real PS2."
        case .nsz, .xcz:
            return "A losslessly compressed Switch dump. It can be turned back into the original file at any time."
        case .wux:
            return "A compressed Wii U disc image that Cemu can read."
        }
    }

    var worksWith: String? {
        switch self {
        case .chd: return "RetroArch, DuckStation, PCSX2, PPSSPP, Flycast"
        case .rvz: return "Dolphin"
        case .wbfs: return "USB Loader GX, WiiFlow"
        case .cso: return "PSP custom firmware, PPSSPP"
        case .zso: return "Open PS2 Loader"
        case .nsz, .xcz: return "Modded Switch (installers that read NSZ), Ryujinx-based emulators"
        case .wux: return "Cemu"
        case .iso: return nil
        }
    }
}

enum FormatCatalog {
    /// Formats a game can become, best-for-emulators first. Empty means there is
    /// nothing useful to convert to (see `reasonNotConvertible`).
    static func options(for game: DetectedGame) -> [TargetFormat] {
        switch (game.system, game.format) {
        case (.ps1, .binCue), (.ps1, .iso),
             (.saturn, .binCue), (.saturn, .iso),
             (.segaCD, .binCue), (.segaCD, .iso),
             (.cdGeneric, .binCue), (.cdGeneric, .iso),
             (.dreamcast, .gdi), (.dreamcast, .binCue):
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
        case (.nintendoDisc, .gcz), (.nintendoDisc, .wia), (.nintendoDisc, .ciso):
            return [.rvz, .iso]
        case (.nintendoSwitch, .nsp):
            return [.nsz]
        case (.nintendoSwitch, .xci):
            return [.xcz]
        case (.wiiU, .wud):
            return [.wux]
        default:
            return []
        }
    }

    /// Why a game has no conversion, in one plain line.
    static func reasonNotConvertible(_ game: DetectedGame) -> String {
        switch game.format {
        case .chd, .rvz, .cso, .zso, .nsz, .xcz, .wua:
            return "Already in the best format"
        case .wux:
            return "Already compressed. WUA support comes in a later update"
        case .cartridge:
            return "Cartridge games are already small. Nothing to do"
        case .threeDS:
            return "3DS compression comes in a later update"
        case .bin:
            return "Drop this together with its .cue file"
        case .ecm:
            return "Use Advanced tools › ECM to unpack this first"
        case .img:
            return "Use Advanced tools › CHD for .img files"
        default:
            if game.system == .xbox { return "Xbox games are supported in a later update" }
            return "MacMan can't convert this yet"
        }
    }

    // MARK: Remembered picks

    private static func prefKey(_ system: GameSystem) -> String { "targetPick.\(system.rawValue)" }

    /// The target to use: the user's last pick for this system if it's on offer,
    /// otherwise the default.
    static func preferredTarget(for game: DetectedGame) -> TargetFormat? {
        let options = options(for: game)
        if let raw = UserDefaults.standard.string(forKey: prefKey(game.system)),
           let saved = TargetFormat(rawValue: raw), options.contains(saved) {
            return saved
        }
        return options.first
    }

    static func remember(_ target: TargetFormat, for system: GameSystem) {
        UserDefaults.standard.set(target.rawValue, forKey: prefKey(system))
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
        case .iso:
            return game.format == .wbfs ? 1.6 : 2.0
        case .cso: return 0.8
        case .zso: return 0.85
        case .nsz, .xcz: return 0.75
        case .wux: return 0.45
        }
    }

    static func savingPhrase(ratio: Double) -> String {
        if ratio >= 1.05 { return "larger, but uncompressed" }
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
