import Foundation

enum CHDManOperation {
    /// CD-based media (PS1, Dreamcast, Saturn, Sega CD) from a cue/gdi/bin/img/iso.
    case createCD(input: URL, output: URL)
    /// DVD-based media (PS2, PSP, GameCube, Wii) from an ISO. `createcd` rejects these.
    case createDVD(input: URL, output: URL)
    case extractToCue(chd: URL, cueOutput: URL, binOutput: URL)
    /// Extract a Dreamcast (GD-ROM) CHD to a .gdi plus its track files.
    case extractToGDI(chd: URL, gdiOutput: URL)
    /// Extract a DVD-based CHD back to a raw ISO via `extractdvd`.
    case extractToISO(chd: URL, output: URL)
}

struct CHDManTool {
    let executableURL: URL
    /// Optional `-c` codec list for create operations. nil keeps chdman's defaults,
    /// which every CHD reader supports.
    var codecs: String? = nil

    /// Smaller output using zstd. A few older emulator cores can't read these.
    static let smallestCDCodecs = "cdzs,cdzl,cdfl"
    static let smallestDVDCodecs = "zstd"

    /// Checks a CHD's internal checksums. Throws if the file is damaged.
    @discardableResult
    func verify(input: URL, onOutput: @escaping @Sendable (String) -> Void = { _ in }) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["verify", "-i", input.path],
            onOutput: onOutput
        )
    }

    @discardableResult
    func run(
        operation: CHDManOperation,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        let args = arguments(for: operation)
        return try await ToolRunner.run(
            executableURL: executableURL,
            arguments: args,
            onOutput: onOutput
        )
    }

    private func arguments(for operation: CHDManOperation) -> [String] {
        // `-f` forces overwriting an existing output. Without it chdman aborts with
        // "file already exists" on any re-run, or when a partial file is left behind
        // by a cancelled job (Cancel terminates chdman mid-write).
        let codecArgs = codecs.map { ["-c", $0] } ?? []
        switch operation {
        case .createCD(let input, let output):
            return ["createcd", "-f"] + codecArgs + ["-i", input.path, "-o", output.path]
        case .createDVD(let input, let output):
            // `-hs 2048`: one 2048-byte sector per hunk. Since MAME 0.263 the default
            // DVD hunk size is larger, which PPSSPP can't read (PSP) and which causes
            // trouble in PS2 emulators, so it is always set explicitly.
            return ["createdvd", "-f", "-hs", "2048"] + codecArgs + ["-i", input.path, "-o", output.path]
        case .extractToCue(let chd, let cueOutput, let binOutput):
            return ["extractcd", "-f", "-i", chd.path, "-o", cueOutput.path, "-ob", binOutput.path]
        case .extractToGDI(let chd, let gdiOutput):
            return ["extractcd", "-f", "-i", chd.path, "-o", gdiOutput.path]
        case .extractToISO(let chd, let output):
            return ["extractdvd", "-f", "-i", chd.path, "-o", output.path]
        }
    }

    enum DiscMedia {
        case cd
        case dvd
    }

    /// Largest data payload a CD can hold: 99 minutes × 75 sectors × 2048 bytes.
    /// An ISO bigger than this can only have come from a DVD or UMD.
    static let maxCDImageBytes: Int64 = 99 * 60 * 75 * 2048

    /// Guess whether an `.iso` came from a CD or a DVD, so the user doesn't have to.
    ///
    /// - GameCube and Wii images are recognised by their disc header magic → DVD.
    /// - PSP UMD images carry "PSP GAME" as the ISO 9660 system identifier → DVD
    ///   (many are small enough to pass for a CD, so size alone would misfile them).
    /// - Anything else is decided by size: larger than a CD can hold → DVD, else CD.
    ///   This sorts PS2 CD titles from DVD titles; a rare PS2 DVD title small enough
    ///   to fit on a CD still needs the manual DVD override.
    static func detectMedia(forISO url: URL) -> DiscMedia {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .cd }
        defer { try? handle.close() }

        let size = (try? handle.seekToEnd()).map { Int64($0) } ?? 0

        // GameCube magic at 0x1C, Wii magic at 0x18 (big-endian).
        if let header = try? readBytes(handle, offset: 0, count: 0x20), header.count == 0x20 {
            let wii = header[0x18..<0x1C].elementsEqual([0x5D, 0x1C, 0x9E, 0xA3])
            let gc = header[0x1C..<0x20].elementsEqual([0xC2, 0x33, 0x9F, 0x3D])
            if wii || gc { return .dvd }
        }

        // ISO 9660 primary volume descriptor at sector 16 (0x8000):
        // "CD001" at +1, system identifier (32 bytes, space padded) at +8.
        if let pvd = try? readBytes(handle, offset: 0x8000, count: 40), pvd.count == 40,
           pvd[1..<6].elementsEqual(Array("CD001".utf8)) {
            let systemID = String(decoding: pvd[8..<40], as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
            if systemID == "PSP GAME" { return .dvd }
        }

        return size > maxCDImageBytes ? .dvd : .cd
    }

    private static func readBytes(_ handle: FileHandle, offset: UInt64, count: Int) throws -> [UInt8] {
        try handle.seek(toOffset: offset)
        return Array(try handle.read(upToCount: count) ?? Data())
    }

    static func outputURL(for input: URL, outputDir: URL?) -> URL {
        let dir = outputDir ?? input.deletingLastPathComponent()
        return dir
            .appendingPathComponent(input.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("chd")
    }
}
