import Foundation

/// A named set of Organize choices: layout, filters, regions, format options
/// and (optionally) where the library goes. Used by Organize, watch folders
/// and Shortcuts.
struct OrganizePreset: Codable, Identifiable, Hashable {
    var id: String { name }
    let name: String
    let options: OrganizeOptions
    let destinationPath: String?

    static func == (a: OrganizePreset, b: OrganizePreset) -> Bool { a.name == b.name }
    func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

enum PresetStore {
    private static let key = "organize.presets"

    static func all() -> [OrganizePreset] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let presets = try? JSONDecoder().decode([OrganizePreset].self, from: data) else { return [] }
        return presets.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func preset(named name: String) -> OrganizePreset? { all().first { $0.name == name } }

    static func save(_ preset: OrganizePreset) {
        var presets = all().filter { $0.name != preset.name }
        presets.append(preset)
        if let data = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func delete(_ name: String) {
        let presets = all().filter { $0.name != name }
        if let data = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(data, forKey: key) }
    }
}
