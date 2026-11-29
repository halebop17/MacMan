import Foundation

/// Converts one game safely: write into a hidden temp folder on the destination
/// volume, verify, then move every produced file into place. Shared by Convert
/// and Organize. Tool paths are captured up front so this runs off the main actor.
struct GameJob: @unchecked Sendable {
    let tools: [String: URL]
    let switchKeys: URL?
    /// Split WBFS output into 4 GB parts (for FAT32 drives).
    var splitForFAT32 = false

    @MainActor
    init(detector: ToolDetector) {
        var map: [String: URL] = [:]
        for tool in detector.tools { if let url = tool.executableURL { map[tool.id] = url } }
        tools = map
        switchKeys = ConvertEngine.switchKeysURL()
    }

    /// Converts `game` into `output` (its folder must be writable). Returns the
    /// bytes written. Throws without leaving anything behind on failure.
    func produce(_ game: DetectedGame, to target: TargetFormat, output: URL, compression: CompressionLevel,
                 log: LogBuffer, relay: ProgressRelay, phase: @escaping @Sendable (String) -> Void) async throws -> Int64 {
        let fm = FileManager.default
        let destDir = output.deletingLastPathComponent()
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        let tempDir = try TempRegistry.makeTempDir(in: destDir)
        defer { TempRegistry.remove(tempDir) }

        phase(target.isUncompressed && FormatCatalog.keepsByDefault(game) ? "Unpacking" : "Converting")
        let produced = try await convert(game, to: target, tempOutput: tempDir.appendingPathComponent(output.lastPathComponent),
                                         tempDir: tempDir, compression: compression, log: log, relay: relay)
        guard fm.fileExists(atPath: produced.path), GameDetector.fileSize(produced) > 0 else { throw ConvertError.noOutput }

        phase("Verifying")
        do {
            try await verify(produced, target: target, game: game, log: log)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw ConvertError.notVerified
        }
        try Task.checkCancellation()

        // The main file plus any companions (a .cue's .bin, a .gdi's tracks).
        var bytes: Int64 = 0
        for file in try fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil) {
            let destination = file.standardizedFileURL == produced.standardizedFileURL
                ? output : destDir.appendingPathComponent(file.lastPathComponent)
            bytes += GameDetector.fileSize(file)
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: file)
            } else {
                try fm.moveItem(at: file, to: destination)
            }
        }
        return bytes
    }


    private func executable(_ toolID: String) throws -> URL {
        guard let url = tools[toolID] else { throw ToolRunnerError.toolNotFound(toolID) }
        return url
    }

    func convert(_ game: DetectedGame, to target: TargetFormat, tempOutput: URL, tempDir: URL,
                         compression: CompressionLevel, log: LogBuffer, relay: ProgressRelay) async throws -> URL {
        let input = game.primaryURL
        let onLine: @Sendable (String) -> Void = { line in
            log.append(line)
            if let p = ProgressRelay.percent(in: line) { relay.report(p) }
        }
        let smallest = compression == .smallest

        switch target {
        case .chd:
            let media = Self.chdMedia(for: game)
            var chd = CHDManTool(executableURL: try executable("chdman"))
            if smallest { chd.codecs = media == .dvd ? CHDManTool.smallestDVDCodecs : CHDManTool.smallestCDCodecs }
            let op: CHDManOperation = media == .dvd
                ? .createDVD(input: input, output: tempOutput)
                : .createCD(input: input, output: tempOutput)
            try await chd.run(operation: op, onOutput: onLine)
            return tempOutput

        case .binCue:
            let chd = CHDManTool(executableURL: try executable("chdman"))
            try await chd.run(operation: .extractToCue(chd: input, cueOutput: tempOutput,
                                                       binOutput: tempOutput.deletingPathExtension().appendingPathExtension("bin")),
                              onOutput: onLine)
            return tempOutput

        case .gdi:
            let chd = CHDManTool(executableURL: try executable("chdman"))
            try await chd.run(operation: .extractToGDI(chd: input, gdiOutput: tempOutput), onOutput: onLine)
            return tempOutput

        case .iso where game.format == .chd:
            let chd = CHDManTool(executableURL: try executable("chdman"))
            try await chd.run(operation: .extractToISO(chd: input, output: tempOutput), onOutput: onLine)
            return tempOutput

        case .iso where game.format == .cso || game.format == .zso:
            let maxcso = MaxCSOTool(executableURL: try executable("maxcso"))
            try await maxcso.decompress(input: input, output: tempOutput, onOutput: onLine)
            return tempOutput

        case .rvz, .iso:
            let dolphin = DolphinTool(executableURL: try executable("dolphin-tool"))
            try await dolphin.convert(input: input, output: tempOutput, format: target == .rvz ? .rvz : .iso,
                                      compression: .zstd, compressionLevel: smallest ? 19 : 5, onOutput: onLine)
            return tempOutput

        case .nsp, .xci:
            let nsz = NszTool(executableURL: try executable("nsz"), keysURL: switchKeys)
            return try await nsz.decompress(input: input, outputDir: tempDir,
                                            onLog: { log.append($0) },
                                            onProgress: { p, _ in if let p { relay.report(p) } })

        case .z3ds:
            guard let kind = Z3DS.kind(of: input) else { throw Z3DS.Z3DSError.notA3DSFile }
            try await Task.detached(priority: .userInitiated) {
                try Z3DS.compress(input: input, output: tempOutput, kind: kind) { relay.report($0) }
            }.value
            return tempOutput

        case .wua:
            try await WUA.pack(game.wiiUTitles, output: tempOutput) { relay.report($0) }
            return tempOutput

        case .original3DS:
            try await Task.detached(priority: .userInitiated) {
                try Z3DS.decompress(input: input, output: tempOutput) { relay.report($0) }
            }.value
            return tempOutput

        case .wud:
            guard let java = WiiUTool.findJava(), let jar = WiiUTool.jarURL() else {
                throw ToolRunnerError.toolNotFound("JWUDTool")
            }
            try await WiiUTool(javaURL: java, jarURL: jar).run(operation: .decompress(input: input, output: tempOutput),
                                                              onOutput: onLine)
            return tempOutput

        case .wbfs:
            let wit = WitTool(executableURL: try executable("wit"))
            try await wit.convert(input: input, output: tempOutput, format: .wbfs, split: splitForFAT32, onOutput: onLine)
            return tempOutput

        case .cso, .zso:
            let maxcso = MaxCSOTool(executableURL: try executable("maxcso"))
            try await maxcso.compress(input: input, output: tempOutput, zso: target == .zso, onOutput: onLine)
            return tempOutput

        case .nsz, .xcz:
            let nsz = NszTool(executableURL: try executable("nsz"), keysURL: switchKeys)
            var options = NszOptions()
            options.verification = .quick
            return try await nsz.compress(input: input, outputDir: tempDir, options: options,
                                          onLog: { log.append($0) },
                                          onProgress: { p, _ in if let p { relay.report(p) } })

        case .wux:
            guard let java = WiiUTool.findJava(), let jar = WiiUTool.jarURL() else {
                throw ToolRunnerError.toolNotFound("JWUDTool")
            }
            try await WiiUTool(javaURL: java, jarURL: jar).run(operation: .compress(input: input, output: tempOutput),
                                                              onOutput: onLine)
            return tempOutput
        }
    }

    /// Checks a finished file with the tool that understands it. Throws if it's damaged.
    ///
    /// Compressed output is read back in full. Unpacked output can't be checked
    /// against anything inside itself; the unpacking tool already checked the
    /// compressed data as it read it, so the file only has to be there.
    func verify(_ file: URL, target: TargetFormat, game: DetectedGame, log: LogBuffer) async throws {
        let onLine: @Sendable (String) -> Void = { log.append($0) }
        if target.isUncompressed && game.format != .iso {
            guard GameDetector.fileSize(file) > 0 else { throw ConvertError.notVerified }
            return
        }
        switch target {
        case .chd:
            try await CHDManTool(executableURL: try executable("chdman")).verify(input: file, onOutput: onLine)
        case .binCue, .gdi, .nsp, .xci, .wud, .original3DS:
            guard GameDetector.fileSize(file) > 0 else { throw ConvertError.notVerified }
        case .wua:
            try await Task.detached(priority: .userInitiated) { try WUA.verify(file) }.value
        case .z3ds:
            // Unpack the whole file again and compare it with the original.
            let source = game.primaryURL
            let matches = try await Task.detached(priority: .userInitiated) {
                try Z3DS.decompress(input: file, output: nil) == Z3DS.crc32(of: source)
            }.value
            guard matches else { throw ConvertError.notVerified }
        case .rvz, .iso:
            try await DolphinTool(executableURL: try executable("dolphin-tool")).verify(input: file, onOutput: onLine)
        case .wbfs:
            try await WitTool(executableURL: try executable("wit")).verify(input: file, onOutput: onLine)
        case .cso, .zso:
            try await MaxCSOTool(executableURL: try executable("maxcso")).check(input: file, onOutput: onLine)
        case .nsz, .xcz:
            // nsz already verified the file while writing it (-Q).
            break
        case .wux:
            guard GameDetector.fileSize(file) > 0 else { throw ConvertError.notVerified }
        }
    }

    static func chdMedia(for game: DetectedGame) -> CHDManTool.DiscMedia {
        guard game.format == .iso else { return .cd }
        switch game.system {
        case .psp, .gamecube, .wii, .nintendoDisc: return .dvd
        case .ps2: return CHDManTool.detectMedia(forISO: game.primaryURL)
        default: return .cd
        }
    }

}
