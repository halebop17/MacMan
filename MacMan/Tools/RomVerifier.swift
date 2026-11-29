import Foundation
import CryptoKit

struct RomHashes: Equatable {
    let crc32: String
    let md5: String
    let sha1: String
}

struct DATEntry: Identifiable {
    let id = UUID()
    let gameName: String
    let romName: String
    let size: UInt64?
    let crc32: String?
    let md5: String?
    let sha1: String?
}

struct DATFile {
    let header: String
    var version: String = ""
    var date: String = ""
    let entries: [DATEntry]

    /// Look up a ROM by computed hashes. Matches on SHA1 first, then MD5, then CRC32.
    func match(_ hashes: RomHashes) -> DATEntry? {
        let sha = hashes.sha1.lowercased()
        if let hit = entries.first(where: { ($0.sha1?.lowercased() ?? "") == sha && !sha.isEmpty }) {
            return hit
        }
        let md5 = hashes.md5.lowercased()
        if let hit = entries.first(where: { ($0.md5?.lowercased() ?? "") == md5 && !md5.isEmpty }) {
            return hit
        }
        let crc = hashes.crc32.lowercased()
        return entries.first { ($0.crc32?.lowercased() ?? "") == crc && !crc.isEmpty }
    }
}

enum RomVerifier {
    private static let chunkSize = 1024 * 1024  // 1 MiB

    /// Stream-hash a file in 1 MiB chunks. Calls `onProgress` with a 0…1 value
    /// after each chunk so the UI can show progress on big ISOs.
    static func hash(
        url: URL,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> RomHashes {
        try await Task.detached(priority: .userInitiated) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }

            let total = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            var crc = CRC32()
            var md5 = Insecure.MD5()
            var sha1 = Insecure.SHA1()
            var consumed: Int64 = 0

            while true {
                let data = handle.readData(ofLength: chunkSize)
                if data.isEmpty { break }
                data.withUnsafeBytes { buf in
                    if let ptr = buf.bindMemory(to: UInt8.self).baseAddress {
                        crc.update(bytes: ptr, count: data.count)
                    }
                }
                md5.update(data: data)
                sha1.update(data: data)
                consumed += Int64(data.count)
                if total > 0 {
                    onProgress(Double(consumed) / Double(total))
                }
            }

            let md5Hex = md5.finalize().map { String(format: "%02x", $0) }.joined()
            let sha1Hex = sha1.finalize().map { String(format: "%02x", $0) }.joined()
            return RomHashes(
                crc32: String(format: "%08x", crc.finalValue),
                md5: md5Hex,
                sha1: sha1Hex
            )
        }.value
    }

    /// Parse a No-Intro / Redump style DAT XML file.
    static func parseDAT(url: URL) throws -> DATFile {
        let parser = DATParser()
        guard let xmlParser = XMLParser(contentsOf: url) else {
            throw NSError(domain: "DAT", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not read DAT file"])
        }
        xmlParser.delegate = parser
        guard xmlParser.parse() else {
            throw xmlParser.parserError ?? NSError(domain: "DAT", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to parse DAT"])
        }
        return DATFile(header: parser.header, version: parser.version, date: parser.date, entries: parser.entries)
    }
}

// MARK: - CRC32 (pure Swift, table-driven)

struct CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1
        }
        return c
    }

    private var value: UInt32 = 0xFFFFFFFF

    mutating func update(bytes: UnsafePointer<UInt8>, count: Int) {
        var c = value
        for i in 0..<count {
            c = CRC32.table[Int((c ^ UInt32(bytes[i])) & 0xFF)] ^ (c >> 8)
        }
        value = c
    }

    var finalValue: UInt32 { value ^ 0xFFFFFFFF }
}

// MARK: - DAT XML parser

private final class DATParser: NSObject, XMLParserDelegate {
    var header: String = ""
    var entries: [DATEntry] = []

    private var inHeader = false
    private var inGame = false
    private var headerName: String?
    var version = ""
    var date = ""
    private var currentGame: String?
    private var pendingRoms: [DATEntry] = []
    private var elementText = ""

    func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?, qualifiedName: String?, attributes attrs: [String: String]) {
        elementText = ""
        switch el {
        case "header":
            inHeader = true
        case "game", "machine":
            inGame = true
            currentGame = attrs["name"]
        case "rom" where inGame:
            let entry = DATEntry(
                gameName: currentGame ?? "",
                romName: attrs["name"] ?? "",
                size: attrs["size"].flatMap(UInt64.init),
                crc32: attrs["crc"],
                md5: attrs["md5"],
                sha1: attrs["sha1"]
            )
            pendingRoms.append(entry)
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        elementText += string
    }

    func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
        switch el {
        case "header":
            inHeader = false
            if let name = headerName { header = name }
        case "name" where inHeader:
            headerName = elementText.trimmingCharacters(in: .whitespacesAndNewlines)
        case "version" where inHeader:
            version = elementText.trimmingCharacters(in: .whitespacesAndNewlines)
        case "date" where inHeader:
            date = elementText.trimmingCharacters(in: .whitespacesAndNewlines)
        case "game", "machine":
            inGame = false
            currentGame = nil
            entries.append(contentsOf: pendingRoms)
            pendingRoms = []
        default: break
        }
    }
}
