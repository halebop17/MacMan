import AppIntents
import Foundation

// Shortcuts actions: Convert Games, Check Games, Organize Games (with a preset).

struct ConvertGamesIntent: AppIntent {
    static var title: LocalizedStringResource = "Convert Games"
    static var description = IntentDescription("Converts games to the best format with MacMan. Originals are kept unless you changed that in Options.")
    static var openAppWhenRun = true

    @Parameter(title: "Games", description: "Files, folders or archives")
    var files: [IntentFile]

    @MainActor
    func perform() async throws -> some IntentResult {
        let urls = files.compactMap(\.fileURL)
        AppDelegate.router?.selection = .convert
        AppDelegate.engine?.convertAutomatically(urls)
        return .result()
    }
}

struct CheckGamesIntent: AppIntent {
    static var title: LocalizedStringResource = "Check Games"
    static var description = IntentDescription("Checks games against your DATs in MacMan.")
    static var openAppWhenRun = true

    @Parameter(title: "Games", description: "Files or folders")
    var files: [IntentFile]

    @MainActor
    func perform() async throws -> some IntentResult {
        AppDelegate.router?.selection = .check
        AppDelegate.check?.checkWhenReady(files.compactMap(\.fileURL))
        return .result()
    }
}

struct PresetOptionsProvider: DynamicOptionsProvider {
    func results() async throws -> [String] { PresetStore.all().map(\.name) }
}

struct OrganizeGamesIntent: AppIntent {
    static var title: LocalizedStringResource = "Organize Games"
    static var description = IntentDescription("Organizes a folder of games into a library with one of your MacMan presets. Originals are never changed.")
    static var openAppWhenRun = true

    @Parameter(title: "Folder")
    var folder: IntentFile

    @Parameter(title: "Preset", optionsProvider: PresetOptionsProvider())
    var preset: String

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let url = folder.fileURL else { throw OrganizeIntentError.noFolder }
        guard let saved = PresetStore.preset(named: preset) else { throw OrganizeIntentError.noPreset(preset) }
        guard saved.destinationPath != nil else { throw OrganizeIntentError.noDestination(preset) }
        AppDelegate.router?.selection = .organize
        let started = await AppDelegate.organize?.runAutomatically([url], preset: saved) ?? false
        if !started { throw OrganizeIntentError.busy }
        return .result()
    }
}

enum OrganizeIntentError: Error, CustomLocalizedStringResourceConvertible {
    case noFolder, noPreset(String), noDestination(String), busy

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noFolder: return "Choose a folder to organize."
        case .noPreset(let name): return "There's no MacMan preset called \(name)."
        case .noDestination(let name): return "The preset \(name) has no destination. Save it again from Organize with a destination chosen."
        case .busy: return "MacMan is already organizing. Try again when it's done."
        }
    }
}

struct MacManShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ConvertGamesIntent(), phrases: ["Convert games with \(.applicationName)"],
                    shortTitle: "Convert Games", systemImageName: "arrow.left.arrow.right")
        AppShortcut(intent: CheckGamesIntent(), phrases: ["Check games with \(.applicationName)"],
                    shortTitle: "Check Games", systemImageName: "checkmark.shield")
        AppShortcut(intent: OrganizeGamesIntent(), phrases: ["Organize games with \(.applicationName)"],
                    shortTitle: "Organize Games", systemImageName: "square.grid.2x2")
    }
}
