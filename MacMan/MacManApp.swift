import SwiftUI

@main
struct MacManApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var router = AppRouter()
    @StateObject private var detector: ToolDetector
    @StateObject private var engine: ConvertEngine
    @StateObject private var check: CheckModel
    @StateObject private var organize: OrganizeEngine
    @StateObject private var watch: WatchFolderService

    init() {
        // Remove half-written files from a run that was interrupted by a crash or force-quit.
        TempRegistry.cleanUpLeftovers()
        let detector = ToolDetector()
        _detector = StateObject(wrappedValue: detector)
        let engine = ConvertEngine(detector: detector)
        _engine = StateObject(wrappedValue: engine)
        let check = CheckModel(detector: detector)
        _check = StateObject(wrappedValue: check)
        let organize = OrganizeEngine(detector: detector)
        _organize = StateObject(wrappedValue: organize)
        AppDelegate.engine = engine
        AppDelegate.check = check
        AppDelegate.organize = organize
        let watch = WatchFolderService()
        watch.engine = engine
        watch.organize = organize
        watch.startAll()
        _watch = StateObject(wrappedValue: watch)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(detector)
                .environmentObject(engine)
                .environmentObject(check)
                .environmentObject(router)
                .environmentObject(organize)
                .onAppear { AppDelegate.router = router }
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
                .environmentObject(watch)
        }
    }
}
