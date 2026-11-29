import Foundation

/// Keeps everything that refers to a game by file name in step when Check
/// renames it: .m3u playlists, ES-DE's downloaded artwork, and ES-DE's
/// gamelist.xml files. Without this a rename would break multi-disc games and
/// orphan scraped covers and videos.
enum FrontendSync {
    struct Summary {
        var playlists = 0
        var media = 0
        var gamelistEntries = 0

        var text: String? {
            var parts: [String] = []
            if playlists > 0 { parts.append("\(playlists) \(playlists == 1 ? "playlist" : "playlists")") }
            if media > 0 { parts.append("\(media) artwork \(media == 1 ? "file" : "files")") }
            if gamelistEntries > 0 { parts.append("\(gamelistEntries) ES-DE game list \(gamelistEntries == 1 ? "entry" : "entries")") }
            return parts.isEmpty ? nil : "Also updated " + parts.joined(separator: ", ") + "."
        }
    }

    // MARK: Settings

    enum Key {
        static let enabled = "esde.syncOnRename"
        static let mediaFolder = "esde.mediaFolder"
        static let gamelistFolder = "esde.gamelistFolder"
    }

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: Key.enabled) as? Bool ?? true }

    /// ES-DE's own locations on a Mac, used when nothing was chosen.
    static var defaultMediaFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ES-DE/downloaded_media", isDirectory: true)
    }
    static var defaultGamelistFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ES-DE/gamelists", isDirectory: true)
    }

    static var mediaFolder: URL? { folder(Key.mediaFolder, fallback: defaultMediaFolder) }
    static var gamelistFolder: URL? { folder(Key.gamelistFolder, fallback: defaultGamelistFolder) }

    private static func folder(_ key: String, fallback: URL) -> URL? {
        let path = UserDefaults.standard.string(forKey: key) ?? ""
        let url = path.isEmpty ? fallback : URL(fileURLWithPath: path, isDirectory: true)
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue ? url : nil
    }

    // MARK: After renames

    /// Call after files were renamed (old → new). Updates playlists that list
    /// them, then ES-DE artwork and game lists for every renamed file.
    @discardableResult
    static func apply(_ renames: [(from: URL, to: URL)]) -> Summary {
        guard isEnabled, !renames.isEmpty else { return Summary() }
        var summary = Summary()
        var all = renames
        let playlistRenames = updatePlaylists(for: renames, summary: &summary)
        all += playlistRenames

        let media = mediaFolder
        let gamelists = gamelistFolder
        for r in all where r.from.deletingPathExtension().lastPathComponent != r.to.deletingPathExtension().lastPathComponent {
            if let media { summary.media += renameMedia(r.from, r.to, in: media) }
            if let gamelists { summary.gamelistEntries += updateGamelist(r.from, r.to, in: gamelists) }
        }
        return summary
    }

    // MARK: Playlists

    /// Rewrites .m3u lines that point at renamed discs, and renames a playlist
    /// to the game's official name when all of its discs were renamed.
    private static func updatePlaylists(for renames: [(from: URL, to: URL)], summary: inout Summary) -> [(from: URL, to: URL)] {
        let fm = FileManager.default
        let map = Dictionary(renames.map { ($0.from.standardizedFileURL.path, $0.to) }, uniquingKeysWith: { a, _ in a })
        // Playlists usually sit next to the discs or one folder up (ES-DE's .multidisc style).
        var folders = Set<URL>()
        for r in renames {
            let dir = r.from.deletingLastPathComponent()
            folders.insert(dir)
            folders.insert(dir.deletingLastPathComponent())
        }

        var playlistRenames: [(from: URL, to: URL)] = []
        for folder in folders {
            guard let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            for m3u in entries where m3u.pathExtension.lowercased() == "m3u" {
                guard let text = try? String(contentsOf: m3u, encoding: .utf8) else { continue }
                var changed = false
                var discs = 0, renamedDiscs = 0
                var newDiscNames: [String] = []
                let lines = text.components(separatedBy: .newlines).map { line -> String in
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return line }
                    discs += 1
                    let target = URL(fileURLWithPath: trimmed, relativeTo: folder).standardizedFileURL
                    guard let renamed = map[target.path] else { return line }
                    renamedDiscs += 1
                    changed = true
                    newDiscNames.append(renamed.deletingPathExtension().lastPathComponent)
                    // Keep the line's folder part, swap only the file name.
                    let prefix = (trimmed as NSString).deletingLastPathComponent
                    return prefix.isEmpty ? renamed.lastPathComponent : (prefix as NSString).appendingPathComponent(renamed.lastPathComponent)
                }
                guard changed else { continue }
                try? lines.joined(separator: "\n").write(to: m3u, atomically: true, encoding: .utf8)
                summary.playlists += 1

                if discs > 0, renamedDiscs == discs, let first = newDiscNames.first,
                   let group = DiscName.parse(first)?.group, !group.isEmpty {
                    let target = m3u.deletingLastPathComponent().appendingPathComponent(group).appendingPathExtension("m3u")
                    if target != m3u, !fm.fileExists(atPath: target.path), (try? fm.moveItem(at: m3u, to: target)) != nil {
                        playlistRenames.append((m3u, target))
                    }
                }
            }
        }
        return playlistRenames
    }

    // MARK: ES-DE artwork

    /// ES-DE keeps artwork at downloaded_media/<system>/<type>/<subfolders>/<rom name>.<ext>.
    /// The system is the folder under ROMs that holds the game.
    private static func renameMedia(_ from: URL, _ to: URL, in media: URL) -> Int {
        let fm = FileManager.default
        guard let (system, subpath) = esdeLocation(of: from, matching: media) else { return 0 }
        let systemMedia = media.appendingPathComponent(system, isDirectory: true)
        guard let types = try? fm.contentsOfDirectory(at: systemMedia, includingPropertiesForKeys: [.isDirectoryKey]) else { return 0 }
        let oldBase = from.deletingPathExtension().lastPathComponent
        let newBase = to.deletingPathExtension().lastPathComponent
        var count = 0
        for type in types {
            let dir = subpath.reduce(type) { $0.appendingPathComponent($1, isDirectory: true) }
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for file in files where file.deletingPathExtension().lastPathComponent == oldBase {
                let target = dir.appendingPathComponent(newBase).appendingPathExtension(file.pathExtension)
                if !fm.fileExists(atPath: target.path), (try? fm.moveItem(at: file, to: target)) != nil { count += 1 }
            }
        }
        return count
    }

    /// Finds which ES-DE system a game belongs to: the nearest parent folder
    /// whose name is also a folder in the media (or gamelist) folder.
    private static func esdeLocation(of rom: URL, matching root: URL) -> (system: String, subpath: [String])? {
        var subpath: [String] = []
        var dir = rom.deletingLastPathComponent()
        for _ in 0..<4 {
            let name = dir.lastPathComponent
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path, isDirectory: &isDir), isDir.boolValue {
                return (name, subpath)
            }
            subpath.insert(name, at: 0)
            dir = dir.deletingLastPathComponent()
            if dir.path == "/" { break }
        }
        return nil
    }

    // MARK: ES-DE game lists

    /// Updates `<path>./name.ext</path>` entries in gamelists/<system>/gamelist.xml.
    private static func updateGamelist(_ from: URL, _ to: URL, in gamelists: URL) -> Int {
        guard let (system, subpath) = esdeLocation(of: from, matching: gamelists) else { return 0 }
        let file = gamelists.appendingPathComponent(system).appendingPathComponent("gamelist.xml")
        guard var xml = try? String(contentsOf: file, encoding: .utf8) else { return 0 }
        let prefix = (["."] + subpath).joined(separator: "/")
        let old = "<path>\(escape(prefix + "/" + from.lastPathComponent))</path>"
        let new = "<path>\(escape(prefix + "/" + to.lastPathComponent))</path>"
        let count = xml.components(separatedBy: old).count - 1
        guard count > 0 else { return 0 }
        xml = xml.replacingOccurrences(of: old, with: new)
        try? xml.write(to: file, atomically: true, encoding: .utf8)
        return count
    }

    private static func escape(_ s: String) -> String {
        // ES-DE writes text with only &, < and > escaped.
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
