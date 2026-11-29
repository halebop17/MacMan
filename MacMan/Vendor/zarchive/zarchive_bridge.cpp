// C interface to ZArchive for Swift (MacMan). Based on ZArchive's own tool (src/main.cpp).
#include "zarchive_bridge.h"
#include "zarchive/zarchivewriter.h"
#include "zarchive/zarchivereader.h"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;

namespace {
struct PackContext {
    fs::path output;
    std::ofstream file;
    bool failed = false;
};

void newOutputFile(const int32_t, void* ctx) {
    auto* c = static_cast<PackContext*>(ctx);
    c->file = std::ofstream(c->output, std::ios::binary);
    if (!c->file.is_open()) c->failed = true;
}

void writeOutputData(const void* data, size_t length, void* ctx) {
    auto* c = static_cast<PackContext*>(ctx);
    c->file.write(static_cast<const char*>(data), static_cast<std::streamsize>(length));
    if (!c->file.good()) c->failed = true;
}

bool readTree(ZArchiveReader* reader, const std::string& path, uint64_t& files, uint64_t& bytes) {
    ZArchiveNodeHandle dir = reader->LookUp(path, false, true);
    if (dir == ZARCHIVE_INVALID_NODE) return false;
    std::vector<uint8_t> buffer(256 * 1024);
    uint32_t count = reader->GetDirEntryCount(dir);
    for (uint32_t i = 0; i < count; i++) {
        ZArchiveReader::DirEntry entry;
        if (!reader->GetDirEntry(dir, i, entry)) return false;
        std::string child = path.empty() ? std::string(entry.name) : path + "/" + std::string(entry.name);
        if (entry.isDirectory) {
            if (!readTree(reader, child, files, bytes)) return false;
            continue;
        }
        ZArchiveNodeHandle file = reader->LookUp(child, true, false);
        if (file == ZARCHIVE_INVALID_NODE) return false;
        uint64_t offset = 0;
        while (true) {
            uint64_t n = reader->ReadFromFile(file, offset, buffer.size(), buffer.data());
            if (n == 0) break;
            offset += n;
        }
        if (offset != reader->GetFileSize(file)) return false;
        files += 1;
        bytes += offset;
    }
    return true;
}
} // namespace

extern "C" int macman_zarchive_pack(const char* const* folders, const char* const* names, int count,
                                    const char* outputFile, macman_zarchive_progress progress,
                                    void* context, const volatile int* cancel) {
    std::error_code ec;
    uint64_t total = 0, done = 0;
    for (int i = 0; i < count; i++) {
        for (auto const& e : fs::recursive_directory_iterator(folders[i], ec))
            if (e.is_regular_file(ec)) total += e.file_size(ec);
    }

    PackContext ctx;
    ctx.output = outputFile;
    ZArchiveWriter writer(newOutputFile, writeOutputData, &ctx);
    if (ctx.failed) return -16;

    std::vector<uint8_t> buffer(256 * 1024);
    for (int i = 0; i < count; i++) {
        fs::path root(folders[i]);
        std::string prefix(names[i]);
        if (!writer.MakeDir(prefix.c_str(), false)) return -13;

        // Sorted so the same folder always produces the same archive.
        std::vector<fs::directory_entry> entries;
        for (auto const& e : fs::recursive_directory_iterator(root, ec)) entries.push_back(e);
        std::sort(entries.begin(), entries.end(),
                  [](const fs::directory_entry& a, const fs::directory_entry& b) { return a.path() < b.path(); });

        for (auto const& e : entries) {
            if (cancel && *cancel) return -2;
            std::string rel = fs::relative(e.path(), root, ec).generic_string();
            std::string archivePath = prefix + "/" + rel;
            if (e.is_directory(ec)) {
                if (!writer.MakeDir(archivePath.c_str(), false)) return -13;
            } else if (e.is_regular_file(ec)) {
                if (!writer.StartNewFile(archivePath.c_str())) return -14;
                std::ifstream in(e.path(), std::ios::binary);
                if (!in.is_open()) return -15;
                while (true) {
                    in.read(reinterpret_cast<char*>(buffer.data()), static_cast<std::streamsize>(buffer.size()));
                    std::streamsize n = in.gcount();
                    if (n <= 0) break;
                    writer.AppendData(buffer.data(), static_cast<size_t>(n));
                    done += static_cast<uint64_t>(n);
                    if (progress) progress(done, total, context);
                    if (cancel && *cancel) return -2;
                }
            }
            if (ctx.failed) return -17;
        }
    }
    writer.Finalize();
    ctx.file.close();
    return ctx.failed ? -17 : 0;
}

extern "C" int macman_zarchive_verify(const char* archiveFile, uint64_t* fileCount, uint64_t* totalBytes) {
    ZArchiveReader* reader = ZArchiveReader::OpenFromFile(archiveFile);
    if (!reader) return -11;
    uint64_t files = 0, bytes = 0;
    bool ok = readTree(reader, "", files, bytes);
    delete reader;
    if (fileCount) *fileCount = files;
    if (totalBytes) *totalBytes = bytes;
    return ok ? 0 : -12;
}
