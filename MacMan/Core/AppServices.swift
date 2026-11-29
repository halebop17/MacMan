import AppKit
import CoreSpotlight
import SwiftUI

/// Which screen the main window shows. Shared so Finder and the Dock can switch it.
@MainActor
final class AppRouter: ObservableObject {
    @Published var selection: Destination? = .convert
}

/// Connects Finder and the Dock to the app: the "Compress with MacMan" and
/// "Check with MacMan" right-click items, and files dropped on the Dock icon.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set by the App before launch finishes.
    static var router: AppRouter?
    static var engine: ConvertEngine?
    static var check: CheckModel?
    static var organize: OrganizeEngine?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }

    /// Files dropped on the Dock icon, or opened with MacMan, go to Convert.
    func application(_ application: NSApplication, open urls: [URL]) {
        convert(urls)
    }

    /// A game picked in Spotlight is shown in Finder.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let path = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return false }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        true
    }

    // MARK: Services (Finder right-click)

    @objc func convertWithMacMan(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        convert(Self.fileURLs(from: pboard))
    }

    @objc func checkWithMacMan(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = Self.fileURLs(from: pboard)
        guard !urls.isEmpty else { return }
        Self.router?.selection = .check
        NSApp.activate(ignoringOtherApps: true)
        Self.check?.checkWhenReady(urls)
    }

    private func convert(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Self.router?.selection = .convert
        NSApp.activate(ignoringOtherApps: true)
        guard let engine = Self.engine else { return }
        if engine.phase == .done { engine.clear() }
        engine.add(urls)
    }

    private static func fileURLs(from pboard: NSPasteboard) -> [URL] {
        (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}
