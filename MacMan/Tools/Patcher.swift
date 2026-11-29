import Foundation

/// Patch formats MacMan can apply. Everything except XDelta is handled in Swift.
enum PatchFormat: String, CaseIterable, Identifiable {
    case xdelta = "xdelta3"
    case ips = "ips"
    case bps = "bps"
    case ups = "ups"
    case ppf = "ppf"
    case aps = "aps"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .xdelta: return "XDelta"
        case .ips: return "IPS"
        default: return rawValue.uppercased()
        }
    }

    var fileExtensions: [String] {
        switch self {
        case .xdelta: return ["xdelta", "xdelta3", "vcdiff", "patch"]
        default: return [rawValue]
        }
    }

    static var allExtensions: [String] { allCases.flatMap(\.fileExtensions) }

    static func detect(_ url: URL) -> PatchFormat? {
        let ext = url.pathExtension.lowercased()
        return allCases.first { $0.fileExtensions.contains(ext) }
    }

    /// External tool needed, if any. Only XDelta still uses one.
    var requiredToolID: String? { self == .xdelta ? "xdelta3" : nil }
}

struct XDeltaTool {
    let executableURL: URL

    @discardableResult
    func apply(
        patch: URL,
        source: URL,
        output: URL,
        onOutput: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ToolOutput {
        try await ToolRunner.run(
            executableURL: executableURL,
            arguments: ["-d", "-f", "-s", source.path, patch.path, output.path],
            onOutput: onOutput
        )
    }
}

// MARK: - Native patcher

enum PatchError: LocalizedError {
    case badHeader(String)
    case truncated
    case wrongSource(expected: String, got: String)
    case wrongResult

    var errorDescription: String? {
        switch self {
        case .badHeader(let format): return "This isn't a valid \(format) patch."
        case .truncated: return "The patch file ends too early. It may be damaged."
        case .wrongSource(let expected, let got):
            return "This patch is for a different version of the game (expected CRC32 \(expected), this file is \(got))."
        case .wrongResult: return "The patched file doesn't match the checksum inside the patch."
        }
    }
}

/// Applies IPS, IPS32, BPS, UPS, PPF and APS patches without external tools.
enum SwiftPatcher {
    static func apply(format: PatchFormat, patch patchURL: URL, source sourceURL: URL, output: URL) throws {
        let patch = [UInt8](try Data(contentsOf: patchURL))
        let source = [UInt8](try Data(contentsOf: sourceURL, options: .alwaysMapped))
        let result: [UInt8]
        switch format {
        case .ips: result = try applyIPS(patch, source)
        case .bps: result = try applyBPS(patch, source)
        case .ups: result = try applyUPS(patch, source)
        case .ppf: result = try applyPPF(patch, source)
        case .aps: result = try applyAPS(patch, source)
        case .xdelta: throw PatchError.badHeader("XDelta")
        }
        try Data(result).write(to: output)
    }

    // MARK: IPS / IPS32

    static func applyIPS(_ p: [UInt8], _ source: [UInt8]) throws -> [UInt8] {
        let is32: Bool
        var pos: Int
        if p.starts(with: Array("IPS32".utf8)) { is32 = true; pos = 5 }
        else if p.starts(with: Array("PATCH".utf8)) { is32 = false; pos = 5 }
        else { throw PatchError.badHeader("IPS") }

        var out = source
        let offsetBytes = is32 ? 4 : 3
        let eof: [UInt8] = is32 ? Array("EEOF".utf8) : Array("EOF".utf8)
        while true {
            guard pos + offsetBytes <= p.count else { throw PatchError.truncated }
            if Array(p[pos..<pos + offsetBytes]) == eof {
                pos += offsetBytes
                break
            }
            let offset = Int(be(p, pos, offsetBytes))
            pos += offsetBytes
            guard pos + 2 <= p.count else { throw PatchError.truncated }
            let size = Int(be(p, pos, 2))
            pos += 2
            if size == 0 {
                guard pos + 3 <= p.count else { throw PatchError.truncated }
                let count = Int(be(p, pos, 2))
                let value = p[pos + 2]
                pos += 3
                ensure(&out, offset + count)
                for i in 0..<count { out[offset + i] = value }
            } else {
                guard pos + size <= p.count else { throw PatchError.truncated }
                ensure(&out, offset + size)
                out.replaceSubrange(offset..<offset + size, with: p[pos..<pos + size])
                pos += size
            }
        }
        // Optional truncation extension: three bytes after EOF give the final size.
        if !is32, pos + 3 == p.count {
            let size = Int(be(p, pos, 3))
            if size < out.count { out.removeSubrange(size...) }
        }
        return out
    }

    // MARK: BPS

    static func applyBPS(_ p: [UInt8], _ source: [UInt8]) throws -> [UInt8] {
        guard p.starts(with: Array("BPS1".utf8)), p.count >= 4 + 12 else { throw PatchError.badHeader("BPS") }
        try checkFooter(p, source: source)
        var pos = 4
        let sourceSize = try varint(p, &pos)
        let targetSize = try varint(p, &pos)
        let metaSize = try varint(p, &pos)
        pos += metaSize
        guard sourceSize == source.count else {
            throw PatchError.wrongSource(expected: hex(le32(p, p.count - 12)), got: hex(crc32(source)))
        }

        var out = [UInt8](repeating: 0, count: targetSize)
        var outPos = 0, sourceRel = 0, targetRel = 0
        let end = p.count - 12
        while pos < end {
            let cmd = try varint(p, &pos)
            let length = (cmd >> 2) + 1
            guard outPos + length <= targetSize else { throw PatchError.truncated }
            switch cmd & 3 {
            case 0: // SourceRead
                for i in 0..<length { out[outPos + i] = outPos + i < source.count ? source[outPos + i] : 0 }
            case 1: // TargetRead
                guard pos + length <= end else { throw PatchError.truncated }
                out.replaceSubrange(outPos..<outPos + length, with: p[pos..<pos + length])
                pos += length
            case 2: // SourceCopy
                let d = try varint(p, &pos)
                sourceRel += (d & 1 == 1 ? -1 : 1) * (d >> 1)
                guard sourceRel >= 0, sourceRel + length <= source.count else { throw PatchError.truncated }
                out.replaceSubrange(outPos..<outPos + length, with: source[sourceRel..<sourceRel + length])
                sourceRel += length
            default: // TargetCopy, byte by byte because ranges may overlap
                let d = try varint(p, &pos)
                targetRel += (d & 1 == 1 ? -1 : 1) * (d >> 1)
                guard targetRel >= 0 else { throw PatchError.truncated }
                for i in 0..<length { out[outPos + i] = out[targetRel + i] }
                targetRel += length
            }
            outPos += length
        }
        guard crc32(out) == le32(p, p.count - 8) else { throw PatchError.wrongResult }
        return out
    }

    // MARK: UPS

    static func applyUPS(_ p: [UInt8], _ source: [UInt8]) throws -> [UInt8] {
        guard p.starts(with: Array("UPS1".utf8)), p.count >= 4 + 12 else { throw PatchError.badHeader("UPS") }
        guard crc32(Array(p[0..<p.count - 4])) == le32(p, p.count - 4) else { throw PatchError.badHeader("UPS") }
        var pos = 4
        var sizeA = try varint(p, &pos)
        var sizeB = try varint(p, &pos)
        var crcIn = le32(p, p.count - 12), crcOut = le32(p, p.count - 8)
        let sourceCRC = crc32(source)
        // UPS works both ways: a patched file can be turned back into the original.
        if sourceCRC == crcOut && sourceCRC != crcIn {
            swap(&sizeA, &sizeB)
            swap(&crcIn, &crcOut)
        }
        guard sourceCRC == crcIn, source.count == sizeA else {
            throw PatchError.wrongSource(expected: hex(crcIn), got: hex(sourceCRC))
        }

        var out = [UInt8](repeating: 0, count: sizeB)
        for i in 0..<min(source.count, sizeB) { out[i] = source[i] }
        var offset = 0
        let end = p.count - 12
        while pos < end {
            offset += try varint(p, &pos)
            while true {
                guard pos < end else { throw PatchError.truncated }
                let x = p[pos]; pos += 1
                if offset < sizeB {
                    out[offset] = (offset < source.count ? source[offset] : 0) ^ x
                }
                offset += 1
                if x == 0 { break }
            }
        }
        guard crc32(out) == crcOut else { throw PatchError.wrongResult }
        return out
    }

    // MARK: PPF 1.0 / 2.0 / 3.0

    static func applyPPF(_ p: [UInt8], _ source: [UInt8]) throws -> [UInt8] {
        guard p.count >= 60, p.starts(with: Array("PPF".utf8)) else { throw PatchError.badHeader("PPF") }
        let version = p[5]
        var pos: Int
        var offsetBytes = 4
        var hasUndo = false
        switch version {
        case 0: pos = 56                       // PPF 1.0
        case 1: pos = 1084                     // PPF 2.0: size + 1024-byte check block
        case 2:                                // PPF 3.0
            offsetBytes = 8
            let blockCheck = p[57] != 0
            hasUndo = p[58] != 0
            pos = blockCheck ? 1084 : 60
        default: throw PatchError.badHeader("PPF")
        }

        // An optional FILE_ID.DIZ block sits at the end and isn't patch data.
        var end = p.count
        if let marker = find(Array("@BEGIN_FILE_ID.DIZ".utf8), in: p) { end = marker }

        var out = source
        while pos + offsetBytes + 1 <= end {
            let offset = Int(le(p, pos, offsetBytes))
            pos += offsetBytes
            let length = Int(p[pos]); pos += 1
            guard pos + length <= end else { throw PatchError.truncated }
            ensure(&out, offset + length)
            out.replaceSubrange(offset..<offset + length, with: p[pos..<pos + length])
            pos += length + (hasUndo ? length : 0)
        }
        return out
    }

    // MARK: APS (N64 and GBA)

    static func applyAPS(_ p: [UInt8], _ source: [UInt8]) throws -> [UInt8] {
        if p.starts(with: Array("APS10".utf8)) {
            guard p.count >= 61 else { throw PatchError.truncated }
            let n64Specific = p[5] == 1
            var pos = 7 + 50
            if n64Specific { pos += 1 + 3 + 1 + 8 + 5 }
            let outSize = Int(le(p, pos, 4)); pos += 4
            var out = source
            if out.count != outSize { out = Array(out.prefix(outSize)); ensure(&out, outSize) }
            while pos + 5 <= p.count {
                let offset = Int(le(p, pos, 4)); pos += 4
                let length = Int(p[pos]); pos += 1
                if length != 0 {
                    guard pos + length <= p.count else { throw PatchError.truncated }
                    ensure(&out, offset + length)
                    out.replaceSubrange(offset..<offset + length, with: p[pos..<pos + length])
                    pos += length
                } else {
                    guard pos + 2 <= p.count else { throw PatchError.truncated }
                    let value = p[pos], count = Int(p[pos + 1]); pos += 2
                    ensure(&out, offset + count)
                    for i in 0..<count { out[offset + i] = value }
                }
            }
            return out
        }
        if p.starts(with: Array("APS1".utf8)) {
            // GBA variant: 64 KiB XOR blocks.
            guard p.count >= 12 else { throw PatchError.truncated }
            let targetSize = Int(le32(p, 8))
            var out = source
            if out.count > targetSize { out.removeSubrange(targetSize...) }
            ensure(&out, targetSize)
            var pos = 12
            let block = 0x10000
            while pos + 8 + block <= p.count {
                let offset = Int(le32(p, pos)); pos += 8
                for i in 0..<block where offset + i < targetSize {
                    let src: UInt8 = offset + i < source.count ? source[offset + i] : 0
                    out[offset + i] = src ^ p[pos + i]
                }
                pos += block
            }
            return out
        }
        throw PatchError.badHeader("APS")
    }

    // MARK: Helpers

    private static func checkFooter(_ p: [UInt8], source: [UInt8]) throws {
        guard crc32(Array(p[0..<p.count - 4])) == le32(p, p.count - 4) else { throw PatchError.badHeader("BPS") }
        let expected = le32(p, p.count - 12)
        let actual = crc32(source)
        guard expected == actual else { throw PatchError.wrongSource(expected: hex(expected), got: hex(actual)) }
    }

    /// The variable-length number encoding shared by BPS and UPS.
    private static func varint(_ p: [UInt8], _ pos: inout Int) throws -> Int {
        var data = 0, shift = 1
        while true {
            guard pos < p.count else { throw PatchError.truncated }
            let x = Int(p[pos]); pos += 1
            data += (x & 0x7F) * shift
            if x & 0x80 != 0 { break }
            shift <<= 7
            data += shift
        }
        return data
    }

    private static func ensure(_ out: inout [UInt8], _ size: Int) {
        if out.count < size { out.append(contentsOf: repeatElement(0, count: size - out.count)) }
    }

    private static func be(_ b: [UInt8], _ at: Int, _ n: Int) -> UInt64 {
        (0..<n).reduce(UInt64(0)) { ($0 << 8) | UInt64(b[at + $1]) }
    }

    private static func le(_ b: [UInt8], _ at: Int, _ n: Int) -> UInt64 {
        (0..<n).reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64(b[at + $1]) }
    }

    private static func le32(_ b: [UInt8], _ at: Int) -> UInt32 { UInt32(le(b, at, 4)) }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c = CRC32()
        bytes.withUnsafeBufferPointer { if let base = $0.baseAddress { c.update(bytes: base, count: bytes.count) } }
        return c.finalValue
    }

    private static func hex(_ v: UInt32) -> String { String(format: "%08x", v) }

    private static func find(_ needle: [UInt8], in hay: [UInt8]) -> Int? {
        guard needle.count <= hay.count else { return nil }
        var i = hay.count - needle.count
        while i >= 0 {
            if hay[i] == needle[0] && Array(hay[i..<i + needle.count]) == needle { return i }
            i -= 1
        }
        return nil
    }
}
