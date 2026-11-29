import Foundation

/// What to do when the converted file already exists.
enum ConflictPolicy: String, CaseIterable, Identifiable {
    case overwriteIfBroken
    case skip
    case rename
    case overwrite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overwriteIfBroken: return "Replace only if broken"
        case .skip: return "Skip"
        case .rename: return "Keep both"
        case .overwrite: return "Replace"
        }
    }
}

enum CompressionLevel: String, CaseIterable, Identifiable {
    case standard
    case smallest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Works everywhere"
        case .smallest: return "Smallest"
        }
    }
}

/// The handful of choices in the Options panel, read once when a run starts.
struct ConvertSettings {
    enum Key {
        static let compression = "convert.compression"
        static let outputFolder = "convert.outputFolder"
        static let trashOriginals = "convert.trashOriginals"
        static let conflict = "convert.conflict"
    }

    /// Defaults for a fresh install: moving originals to the Trash (only after the
    /// new file verifies) is the designed behaviour; the Trash keeps it reversible.
    static let defaultTrashOriginals = true

    var compression: CompressionLevel
    /// nil means "next to the originals".
    var outputFolder: URL?
    var trashOriginals: Bool
    var conflict: ConflictPolicy

    static func load(_ defaults: UserDefaults = .standard) -> ConvertSettings {
        let folder = defaults.string(forKey: Key.outputFolder) ?? ""
        return ConvertSettings(
            compression: CompressionLevel(rawValue: defaults.string(forKey: Key.compression) ?? "") ?? .standard,
            outputFolder: folder.isEmpty ? nil : URL(fileURLWithPath: folder, isDirectory: true),
            trashOriginals: defaults.object(forKey: Key.trashOriginals) as? Bool ?? defaultTrashOriginals,
            conflict: ConflictPolicy(rawValue: defaults.string(forKey: Key.conflict) ?? "") ?? .overwriteIfBroken
        )
    }
}
