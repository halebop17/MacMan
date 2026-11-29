import SwiftUI

@main
struct MacManApp: App {
    @StateObject private var detector: ToolDetector
    @StateObject private var engine: ConvertEngine

    init() {
        // Remove half-written files from a run that was interrupted by a crash or force-quit.
        TempRegistry.cleanUpLeftovers()
        let detector = ToolDetector()
        _detector = StateObject(wrappedValue: detector)
        _engine = StateObject(wrappedValue: ConvertEngine(detector: detector))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(detector)
                .environmentObject(engine)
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
        }
    }
}
