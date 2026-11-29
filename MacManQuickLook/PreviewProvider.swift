import QuickLookUI
import UniformTypeIdentifiers

/// Quick Look card for game files: what MacMan knows about the file at a glance.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let game = GameDetector.scan([url]).first
        let size = GameDetector.fileSize(url)

        var rows: [(String, String)] = []
        rows.append(("System", game?.system.displayName ?? "Unknown"))
        rows.append(("Format", game?.format.label ?? url.pathExtension.uppercased()))
        rows.append(("Size", ByteCountFormatter.string(fromByteCount: size, countStyle: .file)))
        if let disc = game?.discNumber { rows.append(("Disc", "\(disc)")) }
        if url.pathExtension.lowercased() == "chd", let media = CHDHeader.media(of: url) {
            rows.append(("Disc type", media == .dvd ? "DVD" : media == .gdrom ? "GD-ROM" : "CD"))
        }

        let html = Self.page(title: game?.name ?? url.deletingPathExtension().lastPathComponent,
                             badge: game?.system.badge ?? url.pathExtension.uppercased(),
                             rows: rows)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 520, height: 280)) { _ in
            Data(html.utf8)
        }
    }

    private static func page(title: String, badge: String, rows: [(String, String)]) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        let table = rows.map { "<tr><td class=k>\(esc($0.0))</td><td>\(esc($0.1))</td></tr>" }.joined()
        return """
        <!doctype html><html><head><meta charset="utf-8"><style>
        :root { color-scheme: light dark; }
        body { font: 13px -apple-system, system-ui, sans-serif; margin: 0; padding: 28px; }
        .badge { display: inline-block; font-weight: 600; font-size: 11px; padding: 4px 10px;
                 border-radius: 6px; background: rgba(127,127,127,.15); }
        h1 { font-size: 20px; margin: 12px 0 18px; font-weight: 650; }
        table { border-collapse: collapse; }
        td { padding: 5px 0; vertical-align: top; }
        td.k { color: rgba(127,127,127,1); padding-right: 28px; }
        .foot { margin-top: 22px; font-size: 11px; color: rgba(127,127,127,1); }
        </style></head><body>
        <span class="badge">\(esc(badge))</span>
        <h1>\(esc(title))</h1>
        <table>\(table)</table>
        <div class="foot">MacMan</div>
        </body></html>
        """
    }
}
