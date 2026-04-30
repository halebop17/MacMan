# MacMan — Changelog

All notable changes to MacMan are documented here, most recent first.

---

## 2026-04-30

### Added — Five new conversion features

**Flips (IPS/BPS patching)**
- New `FlipsTool` struct in `MacMan/Tools/Patcher.swift` alongside `XDeltaTool`. Wraps `flips --apply patch source output`.
- `PatchFormat` gained a `requiredToolID` computed property so `PatchView` can route patches to the correct tool wrapper based on detected format.
- `PatchView` now applies IPS, BPS, and XDelta patches end-to-end. Removed the "IPS/BPS not supported" warning banner.
- ToolDetector entry: `flips`, `.buildFromSource` from `https://github.com/Alcaro/Flips`.

**ECM converter (PS1 BIN compression)**
- New `MacMan/Tools/EcmTool.swift` — wraps `ecm` and `unecm`. Companion binary located via `EcmTool.from(ecmURL:)`, accepting either `unecm` or `ecm-uncompress` naming.
- New `MacMan/Views/EcmConvertView.swift` — drop-zone view with compress/decompress toggle, batch processing, live log.
- ECM tool was already registered in ToolDetector; now wired up to a UI.

**WBFS / ISO converter (GameCube/Wii)**
- New `MacMan/Tools/WitTool.swift` — wraps `wit` (Wiimms ISO Tools) for ISO ↔ WBFS ↔ CISO ↔ WDF conversion. Exposes `--split` for FAT32-friendly 4 GiB chunking.
- `WitFormat` enum: iso, wbfs, ciso, wdf.
- New `MacMan/Views/WBFSConvertView.swift` — segmented format picker, FAT32 split toggle, batch input.
- ToolDetector entry: `wit`, `.buildFromSource` from `https://github.com/Wiimm/wiimms-iso-tools`.

**NKit (lossless GameCube/Wii preservation)**
- New `MacMan/Tools/NKitTool.swift` — wraps `NKit.exe` running under Mono. `NKitOperation` cases: `convertToNKit`, `recoverToISO`, `verify`. `findMono()` helper resolves `mono` from Homebrew paths.
- New `MacMan/Views/NKitConvertView.swift` — banner shown if Mono is missing, otherwise routes through `NKitTool`.
- ToolDetector special-cases `nkit` detection: looks for `NKit.exe` in support bin (instead of an executable named `nkit`) and adds an uninstall path that removes the .exe.
- ToolDetector entry: `nkit`, `.downloadApp` pointing to `https://github.com/Nanook/NKit/releases`.

**ROM Verifier (hash + No-Intro/Redump DAT matching, pure Swift)**
- New `MacMan/Tools/RomVerifier.swift` — streams files in 1 MiB chunks computing CRC32 (table-driven Swift), MD5, and SHA-1 (`CryptoKit.Insecure`). DAT XML parser via `XMLParser`.
- `DATFile.match(_:)` looks up by SHA-1 → MD5 → CRC32 fallback chain.
- New `MacMan/Views/VerifyView.swift` — file drop, optional DAT load, per-file hash display with green/orange match indicator.
- No external tool dependency; no ToolDetector entry.

**UX changes**
- `DropZoneView` now treats an empty `acceptedExtensions` list as "accept any file" so the verifier can ingest arbitrary files.
- `MissingToolBanner` `.downloadApp` button label changed from "Get Dolphin" to "Open Download Page" so it's accurate for NKit too.
- `SidebarItem` expanded from 6 to 10 cases: `chd`, `rvz`, `nkit`, `wbfs`, `wiiu`, `cso`, `ecm`, `patch`, `verify`, `toolStatus`.

### Docs
- Updated `docs/architecture.md` with module references for the four new tool wrappers, the verifier, and updated sidebar enum.
- Created `README.md` at project root covering project overview, build instructions, and full per-mode user guide (ECM, WBFS, NKit, Verify, plus rewritten Patch ROM section reflecting IPS/BPS support).
- Removed `docs/manual.md` — its content now lives in `README.md` at the project root.

---

## 2026-04-25

### Docs
- Created `/docs` folder with `architecture.md`, `log.md`, and `manual.md`.
- `architecture.md` documents key architectural decisions, the module structure, and all public method signatures.
- `log.md` established as the ongoing development changelog.
- Moved `macman-manual.md` from project root to `docs/manual.md`.

---

## 2026-04-21

### Added — .gitignore (`e0fb21c`)
- Added `.gitignore` excluding Xcode user data (`xcuserdata/`, `.xcworkspace/xcuserdata/`) and build artifacts (`DerivedData/`, `build/`, `*.ipa`, `*.dSYM.zip`).

### Added — Wii U support, CHD reverse mode, tool uninstall, user manual (`6f012d6`)

**Wii U conversion (new module)**
- Added `MacMan/Tools/WiiUTool.swift` wrapping JWUDTool (Java-based).
- Supports WUD ↔ WUX compress/decompress, content extraction, ticket/hash extraction, partition decryption, and disc verification.
- Requires Java and a separately downloaded `JWUDTool.jar` (placed in `~/Library/Application Support/MacMan/`).
- Optional `common.key` and `game.key` files for decryption operations.
- Added `MacMan/Views/WiiUConvertView.swift` with 8 operation modes, key file selectors, and Java/JAR availability detection.

**CHD extraction (new mode)**
- Extended `CHDManOperation` with `.extractToCue` and `.extractToISO` cases.
- `CHDConvertView` gained a mode toggle (`To CHD` / `From CHD`) and extraction format selector (Bin/Cue or ISO).

**ToolDetector — major expansion**
- Rewrote `ToolDetector` to support all install methods: `.brew`, `.buildFromSource`, `.downloadApp`, `.downloadJar`, `.notAvailableOnMac`.
- Added `uninstall(toolID:)` to remove binaries from `~/Library/Application Support/MacMan/bin`.
- Added per-tool `installLogs` publishing so `ToolStatusView` can show live build output.
- Added JWUDTool detection logic (JAR in support directory).
- Bundled `maxcso` binary added to `MacMan/Resources/Binaries/`.

**ToolStatusView — expanded**
- Full redesign: shows install path, installation method label, per-tool log panel, and Uninstall button.
- Color-coded status icons: green (found), orange (missing), blue (installing), red (failed).
- Action buttons adapt per install method (Brew Install / Build & Install / Download / Open Download Page).

**Sidebar**
- Added Wii U entry to `SidebarItem` and `ContentView`.

**User manual**
- Added `macman-manual.md` at project root (moved to `docs/manual.md` on 2026-04-25).

---

## 2026-04-20

### Added — Core functionality and initial UI (`658ed36`)

**Core infrastructure**
- `MacMan/Core/ToolRunner.swift` — `ToolRunner` static class for async process execution with line-by-line streaming output. `ToolRunnerError` enum (`toolNotFound`, `processFailed`). `ToolOutput` struct. Thread-safe `OutputCollector`.
- `MacMan/Core/ToolDetector.swift` — Initial `ToolDetector` with Homebrew-based detection for chdman, dolphin-tool, maxcso, xdelta3.
- `MacMan/Core/ConversionJob.swift` — `ConversionJob` (Identifiable, ObservableObject) and `JobQueue` with sequential job processing.

**Tool wrappers**
- `MacMan/Tools/CHDMan.swift` — `CHDManOperation` enum + `CHDManTool` for BIN/CUE and ISO compression.
- `MacMan/Tools/DolphinTool.swift` — `DolphinTool` for GameCube/Wii RVZ/GCZ/WIA conversion with compression options.
- `MacMan/Tools/MaxCSO.swift` — `MaxCSOTool` for PSP CSO compression/decompression with configurable level.
- `MacMan/Tools/Patcher.swift` — `XDeltaTool` for applying and creating XDelta patches. `PatchFormat` enum covering xdelta, ips, bps.

**Views**
- `MacManApp.swift` — App entry point, single `WindowGroup`, min size 900×600, unified toolbar.
- `ContentView.swift` — `NavigationSplitView` sidebar with `SidebarItem` enum (chd, rvz, cso, patch, toolStatus). `SidebarRow` component.
- `CHDConvertView.swift` — Initial CHD compress-only view with batch file support and progress tracking.
- `RVZConvertView.swift` — RVZ/GCZ/WIA conversion with format and compression selectors.
- `CSOConvertView.swift` — CSO compress/decompress toggle with compression level slider.
- `PatchView.swift` — Single-file ROM + patch selector; auto-detects format; warns on unsupported IPS/BPS.
- `ToolStatusView.swift` — Initial tool status grid with install status indicators.
- `DropZoneView.swift` — Reusable drag-and-drop + click-to-browse file input with extension filtering and per-file removal.
- `ConversionLogView.swift` — Collapsible, auto-scrolling log panel with red error line highlighting.
