// C interface to ZArchive for Swift (MacMan). Implemented in zarchive_bridge.cpp.
#ifndef MACMAN_ZARCHIVE_BRIDGE_H
#define MACMAN_ZARCHIVE_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*macman_zarchive_progress)(uint64_t done, uint64_t total, void* context);

/// Packs folders into one ZArchive (.wua). Each input folder is stored under the
/// matching archive name, e.g. "0005000010101a00_v0". Returns 0 on success;
/// a negative value on failure. Setting *cancel to non-zero stops it (-2).
int macman_zarchive_pack(const char* const* folders, const char* const* names, int count,
                         const char* outputFile, macman_zarchive_progress progress,
                         void* context, const volatile int* cancel);

/// Opens an archive and reads every file in it. Returns 0 if all of it reads back.
int macman_zarchive_verify(const char* archiveFile, uint64_t* fileCount, uint64_t* totalBytes);

#ifdef __cplusplus
}
#endif

#endif
