import SwiftUI

@main
struct MacManApp: App {
    @StateObject private var detector: ToolDetector
    @StateObject private var engine: ConvertEngine
    @StateObject private var check: CheckModel

    init() {
        // Remove half-written files from a run that was interrupted by a crash or force-quit.
        TempRegistry.cleanUpLeftovers()
        let detector = ToolDetector()
        _detector = StateObject(wrappedValue: detector)
        _engine = StateObject(wrappedValue: ConvertEngine(detector: detector))
        _check = StateObject(wrappedValue: CheckModel(detector: detector))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(detector)
                .environmentObject(engine)
                .environmentObject(check)
                .frame(minWidth: 900, minHeight: 600)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        Settings {
            SettingsView()
                .environmentObject(detector)
                .environmentObject(check)
        }
    }
}
