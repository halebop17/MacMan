import Foundation

/// Azahar's compressed 3DS container (.zcci, .zcia, .z3dsx, .zcxi).
///
/// Layout, as written by Azahar (src/common/file_derived.*):
///   0x00  "Z3DS"
///   0x04  underlying magic: "NCSD" (CCI/.3ds), "NCCH" (CXI), "CIA\0", "3DSX"
///   0x08  version (1), 0x09 reserved (0), 0x0A header_size u16 (0x20)
///   0x0C  metadata_size u32, 0x10 compressed_size u64, 0x18 uncompressed_size u64
///   All little-endian. Metadata (16-byte aligned) follows the header, then the
///   game data as standard seekable zstd: independent zstd frames followed by a
///   seek-table skippable frame. Frames are 256 KiB (32 MiB for CIA).
enum Z3DS {
    enum Kind: CaseIterable {
        case cci, cxi, cia, threeDSX

        var magic: [UInt8] {
            switch self {
            case .cci: return Array("NCSD".utf8)
            case .cxi: return Array("NCCH".utf8)
            case .cia: return [0x43, 0x49, 0x41, 0x00]
            case .threeDSX: return Array("3DSX".utf8)
            }
        }

        var compressedExtension: String {
            switch self {
            case .cci: return "zcci"
            case .cxi: return "zcxi"
            case .cia: return "zcia"
            case .threeDSX: return "z3dsx"
            }
        }

        /// Azahar's recommended extension for the uncompressed file.
        var plainExtension: String {
            switch self {
            case .cci: return "cci"
            case .cxi: return "cxi"
            case .cia: return "cia"
            case .threeDSX: return "3dsx"
            }
        }

        var frameSize: Int { self == .cia ? 32 * 1024 * 1024 : 256 * 1024 }
    }

    enum Z3DSError: LocalizedError {
        case notA3DSFile, encrypted, badContainer, zstd(String), sizeMismatch

        var errorDescription: String? {
            switch self {
            case .notA3DSFile: return "This doesn't look like a 3DS game file."
            case .encrypted: return "This 3DS game is encrypted. Compressed 3DS files only work with decrypted games."
            case .badContainer: return "This isn't a valid Z3DS file."
            case .zstd(let why): return "Compression failed: \(why)"
            case .sizeMismatch: return "The unpacked game has the wrong size."
            }
        }
    }

    // MARK: Detecting the original file

    /// What kind of 3DS file this is, read from its header.
    static func kind(of url: URL) -> Kind? {
        guard let h = read(url, offset: 0, count: 0x104), h.count >= 0x104 else {
            if let small = read(url, offset: 0, count: 4), small == Kind.threeDSX.magic { return .threeDSX }
            return nil
        }
        if Array(h[0..<4]) == Kind.threeDSX.magic { return .threeDSX }
        if Array(h[0x100..<0x104]) == Kind.cci.magic { return .cci }
        if Array(h[0x100..<0x104]) == Kind.cxi.magic { return .cxi }
        if le32(h, 0) == 0x2020 { return .cia }
        return nil
    }

    /// Whether the game's content is still encrypted. Decrypted dumps set the
    /// NCCH "NoCrypto" flag; decrypted CIAs clear the content "encrypted" bit.
    static func isEncrypted(_ url: URL, kind: Kind) -> Bool {
        switch kind {
        case .threeDSX:
            return false
        case .cxi:
            return ncchEncrypted(url, at: 0)
        case .cci:
            guard let h = read(url, offset: 0x120, count: 4), h.count == 4 else { return false }
            return ncchEncrypted(url, at: UInt64(le32(h, 0)) * 0x200)
        case .cia:
            return ciaEncrypted(url)
        }
    }

    private static func ncchEncrypted(_ url: URL, at offset: UInt64) -> Bool {
        guard let flags = read(url, offset: offset + 0x188, count: 8), flags.count == 8 else { return false }
        return flags[7] & 0x04 == 0
    }

    private static func ciaEncrypted(_ url: URL) -> Bool {
        guard let h = read(url, offset: 0, count: 0x20), h.count == 0x20 else { return false }
        func align(_ v: UInt64) -> UInt64 { (v + 63) & ~63 }
        let certSize = UInt64(le32(h, 0x08)), ticketSize = UInt64(le32(h, 0x0C))
        let tmdOffset = align(0x2020) + align(certSize) + align(ticketSize)
        guard let sigType = read(url, offset: tmdOffset, count: 4), sigType.count == 4 else { return false }
        let sig = be32(sigType, 0)
        let sigBlock: UInt64
        switch sig {
        case 0x10000, 0x10003: sigBlock = 0x200 + 0x3C
        case 0x10001, 0x10004: sigBlock = 0x100 + 0x3C
        case 0x10002, 0x10005: sigBlock = 0x3C + 0x40
        default: return false
        }
        let header = tmdOffset + 4 + sigBlock
        guard let countBytes = read(url, offset: header + 0x9E, count: 2), countBytes.count == 2 else { return false }
        let count = Int(countBytes[0]) << 8 | Int(countBytes[1])
        let chunks = header + 0xC4 + 0x900
        guard count > 0, let records = read(url, offset: chunks, count: count * 0x30), records.count == count * 0x30 else {
            return false
        }
        for i in 0..<count {
            let type = Int(records[i * 0x30 + 6]) << 8 | Int(records[i * 0x30 + 7])
            if type & 0x1 != 0 { return true }
        }
        return false
    }

    // MARK: Compress

    static func compress(input: URL, output: URL, kind: Kind, level: Int32 = 3,
                         progress: (Double) -> Void = { _ in }) throws {
        guard FileManager.default.createFile(atPath: output.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let inHandle = try FileHandle(forReadingFrom: input)
        defer { try? inHandle.close() }
        let out = try FileHandle(forWritingTo: output)
        defer { try? out.close() }

        let total = UInt64(GameDetector.fileSize(input))
        let metadata = metadataBlock(frameSize: kind.frameSize)
        try out.write(contentsOf: header(kind: kind, metadataSize: metadata.count, compressed: 0, uncompressed: 0))
        try out.write(contentsOf: metadata)

        guard let cctx = ZSTD_createCCtx() else { throw Z3DSError.zstd("out of memory") }
        defer { ZSTD_freeCCtx(cctx) }
        let bound = ZSTD_compressBound(kind.frameSize)
        var dst = [UInt8](repeating: 0, count: bound)
        var table: [(compressed: UInt32, decompressed: UInt32)] = []
        var compressedTotal: UInt64 = 0
        var done: UInt64 = 0

        while true {
            try Task.checkCancellation()
            guard let chunk = try inHandle.read(upToCount: kind.frameSize), !chunk.isEmpty else { break }
            let written = chunk.withUnsafeBytes { src in
                ZSTD_compressCCtx(cctx, &dst, bound, src.baseAddress, chunk.count, level)
            }
            if ZSTD_isError(written) != 0 { throw Z3DSError.zstd(String(cString: ZSTD_getErrorName(written))) }
            try out.write(contentsOf: Data(dst[0..<written]))
            table.append((UInt32(written), UInt32(chunk.count)))
            compressedTotal += UInt64(written)
            done += UInt64(chunk.count)
            if total > 0 { progress(Double(done) / Double(total)) }
        }

        // Seek table: a skippable frame listing every frame's sizes.
        var seek = Data()
        seek.append(le(UInt32(0x184D_2A5E)))
        seek.append(le(UInt32(table.count * 8 + 9)))
        for entry in table {
            seek.append(le(entry.compressed))
            seek.append(le(entry.decompressed))
        }
        seek.append(le(UInt32(table.count)))
        seek.append(0) // descriptor: no checksums
        seek.append(le(UInt32(0x8F92_EAB1)))
        try out.write(contentsOf: seek)
        compressedTotal += UInt64(seek.count)

        try out.seek(toOffset: 0)
        try out.write(contentsOf: header(kind: kind, metadataSize: metadata.count,
                                         compressed: compressedTotal, uncompressed: done))
    }

    private static func header(kind: Kind, metadataSize: Int, compressed: UInt64, uncompressed: UInt64) -> Data {
        var d = Data("Z3DS".utf8)
        d.append(contentsOf: kind.magic)
        d.append(1)                       // version
        d.append(0)                       // reserved
        d.append(le(UInt16(0x20)))        // header size
        d.append(le(UInt32(metadataSize)))
        d.append(le(compressed))
        d.append(le(uncompressed))
        return d
    }

    /// Version byte, binary items (type, name length, data length, name, data),
    /// an end item, then zero padding to a 16-byte boundary.
    private static func metadataBlock(frameSize: Int) -> Data {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let items: [(String, String)] = [
            ("compressor", "MacMan \(version)"),
            ("date", stamp),
            ("maxframesize", String(frameSize)),
        ]
        var d = Data([1])
        for (name, value) in items {
            let n = Array(name.utf8), v = Array(value.utf8)
            d.append(1)
            d.append(UInt8(n.count))
            d.append(le(UInt16(v.count)))
            d.append(contentsOf: n)
            d.append(contentsOf: v)
        }
        d.append(contentsOf: [0, 0, 0, 0])
        while d.count % 16 != 0 { d.append(0) }
        return d
    }

    // MARK: Read / decompress

    struct Header {
        let kind: Kind
        let headerSize: Int
        let metadataSize: Int
        let compressedSize: UInt64
        let uncompressedSize: UInt64
    }

    static func header(of url: URL) -> Header? {
        guard let h = read(url, offset: 0, count: 0x20), h.count == 0x20, Array(h[0..<4]) == Array("Z3DS".utf8) else {
            return nil
        }
        let magic = Array(h[4..<8])
        guard let kind = Kind.allCases.first(where: { $0.magic == magic }) else { return nil }
        return Header(kind: kind, headerSize: Int(le16(h, 0x0A)), metadataSize: Int(le32(h, 0x0C)),
                      compressedSize: le64(h, 0x10), uncompressedSize: le64(h, 0x18))
    }

    /// Streams the game data back out. With `output` nil it only reads it
    /// (used to verify a file) and returns the CRC32 of the uncompressed game.
    @discardableResult
    static func decompress(input: URL, output: URL?, progress: (Double) -> Void = { _ in }) throws -> UInt32 {
        guard let h = header(of: input) else { throw Z3DSError.badContainer }
        let inHandle = try FileHandle(forReadingFrom: input)
        defer { try? inHandle.close() }
        try inHandle.seek(toOffset: UInt64(h.headerSize + h.metadataSize))

        var outHandle: FileHandle?
        if let output {
            guard FileManager.default.createFile(atPath: output.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            outHandle = try FileHandle(forWritingTo: output)
        }
        defer { try? outHandle?.close() }

        guard let dctx = ZSTD_createDCtx() else { throw Z3DSError.zstd("out of memory") }
        defer { ZSTD_freeDCtx(dctx) }
        let outCapacity = ZSTD_DStreamOutSize()
        var outBuffer = [UInt8](repeating: 0, count: outCapacity)
        var remaining = h.compressedSize
        var produced: UInt64 = 0
        var crc = CRC32()

        while remaining > 0 {
            try Task.checkCancellation()
            let want = Int(min(remaining, UInt64(ZSTD_DStreamInSize())))
            guard let chunk = try inHandle.read(upToCount: want), !chunk.isEmpty else { throw Z3DSError.badContainer }
            remaining -= UInt64(chunk.count)
            try chunk.withUnsafeBytes { src in
                var inBuf = ZSTD_inBuffer(src: src.baseAddress, size: chunk.count, pos: 0)
                while inBuf.pos < inBuf.size {
                    let count: Int = try outBuffer.withUnsafeMutableBytes { dst in
                        var outBuf = ZSTD_outBuffer(dst: dst.baseAddress, size: outCapacity, pos: 0)
                        let r = ZSTD_decompressStream(dctx, &outBuf, &inBuf)
                        if ZSTD_isError(r) != 0 { throw Z3DSError.zstd(String(cString: ZSTD_getErrorName(r))) }
                        return outBuf.pos
                    }
                    if count > 0 {
                        outBuffer.withUnsafeBufferPointer { crc.update(bytes: $0.baseAddress!, count: count) }
                        try outHandle?.write(contentsOf: Data(outBuffer[0..<count]))
                        produced += UInt64(count)
                    }
                }
            }
            if h.uncompressedSize > 0 { progress(Double(produced) / Double(h.uncompressedSize)) }
        }
        guard produced == h.uncompressedSize else { throw Z3DSError.sizeMismatch }
        return crc.finalValue
    }

    // MARK: Helpers

    private static func read(_ url: URL, offset: UInt64, count: Int) -> [UInt8]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.read(upToCount: count) else { return nil }
        return Array(data)
    }

    private static func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private static func le16(_ b: [UInt8], _ at: Int) -> UInt16 { UInt16(b[at]) | UInt16(b[at + 1]) << 8 }
    private static func le32(_ b: [UInt8], _ at: Int) -> UInt32 { (0..<4).reversed().reduce(0) { $0 << 8 | UInt32(b[at + $1]) } }
    private static func le64(_ b: [UInt8], _ at: Int) -> UInt64 { (0..<8).reversed().reduce(0) { $0 << 8 | UInt64(b[at + $1]) } }
    private static func be32(_ b: [UInt8], _ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 << 8 | UInt32(b[at + $1]) } }

    /// CRC32 of a whole file, for checking a round trip.
    static func crc32(of url: URL) throws -> UInt32 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var crc = CRC32()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            chunk.withUnsafeBytes { if let p = $0.bindMemory(to: UInt8.self).baseAddress { crc.update(bytes: p, count: chunk.count) } }
        }
        return crc.finalValue
    }
}
