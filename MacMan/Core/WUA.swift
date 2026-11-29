import Foundation

/// Cemu's Wii U archive (.wua), a ZArchive file holding one or more titles.
/// Written by the ZArchive library compiled into MacMan (Vendor/zarchive).
enum WUA {
    enum WUAError: LocalizedError {
        case failed(Int32), cancelled, damaged

        var errorDescription: String? {
            switch self {
            case .failed(let code): return "Couldn't write the Wii U archive (error \(code))."
            case .cancelled: return "Stopped."
            case .damaged: return "The Wii U archive doesn't read back correctly."
            }
        }
    }

    private final class ProgressBox {
        let report: (Double) -> Void
        init(_ report: @escaping (Double) -> Void) { self.report = report }
    }

    /// Packs the titles (base game plus any update and DLC) into one archive.
    static func pack(_ titles: [WiiUTitle], output: URL, progress: @escaping (Double) -> Void = { _ in }) async throws {
        let cancel = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
        cancel.initialize(to: 0)
        defer { cancel.deallocate() }
        let box = Unmanaged.passRetained(ProgressBox(progress))
        defer { box.release() }
        let context = box.toOpaque()
        let cancelAddress = UInt(bitPattern: cancel)

        let code: Int32 = try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) { () -> Int32 in
                let folders = titles.map { strdup($0.folder.path) }
                let names = titles.map { strdup($0.archiveName) }
                defer { (folders + names).forEach { free($0) } }
                let folderPtrs = folders.map { UnsafePointer<CChar>($0) }
                let namePtrs = names.map { UnsafePointer<CChar>($0) }
                return folderPtrs.withUnsafeBufferPointer { f in
                    namePtrs.withUnsafeBufferPointer { n in
                        macman_zarchive_pack(f.baseAddress, n.baseAddress, Int32(titles.count), output.path, { done, total, ctx in
                            guard let ctx, total > 0 else { return }
                            Unmanaged<ProgressBox>.fromOpaque(ctx).takeUnretainedValue().report(Double(done) / Double(total))
                        }, context, UnsafePointer(bitPattern: cancelAddress))
                    }
                }
            }.value
        } onCancel: {
            UnsafeMutablePointer<Int32>(bitPattern: cancelAddress)?.pointee = 1
        }
        if code == -2 { throw WUAError.cancelled }
        guard code == 0 else { throw WUAError.failed(code) }
    }

    /// Reads every file in the archive back out.
    static func verify(_ archive: URL) throws {
        var files: UInt64 = 0, bytes: UInt64 = 0
        guard macman_zarchive_verify(archive.path, &files, &bytes) == 0, files > 0 else { throw WUAError.damaged }
    }

}
