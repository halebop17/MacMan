# MacMan Manual

## Overview

MacMan is a macOS utility for converting and patching game images and disc archives. It currently supports:

- CHD compression and extraction
- GameCube/Wii RVZ/GCZ conversion
- PSP CSO/ZSO compression and decompression
- ROM patching with XDelta
- Tool status and automatic tool installation checks

Use the sidebar to switch between modes.

---

## CHD Mode

### What it does

The CHD view lets you:

- compress disc images into CHD format
- extract CHD files back into a usable disc image format

### Supported inputs

**Compress to CHD** accepts:

- `.cue` (recommended for BIN/CUE sets)
- `.bin` / `.img` / `.iso` / `.gdi`

**Extract from CHD** accepts:

- `.chd`

### How to use

1. Choose `To CHD` or `From CHD` using the mode selector.
2. Drag and drop one or more supported files into the drop zone.
3. Optionally choose an output folder.
4. Click the action button.

### Compress to CHD

- If your source is a BIN/CUE set, select the `.cue` file.
- If your source is a raw disc image, select the `.iso`, `.img`, or `.gdi` file.
- MacMan uses `chdman createcd` to produce a `.chd` file.

### Extract from CHD

- Select a `.chd` file.
- Choose either `Bin/Cue` or `ISO` extraction.
- `Bin/Cue` produces a `.cue` file plus a matching `.bin` image.
- `ISO` produces a single `.iso` image.

---

## RVZ / GCZ Mode

### What it does

Convert GameCube/Wii disc images using Dolphin's conversion tools.

### Supported inputs

- `.iso`
- `.gcm`
- `.gcz`
- `.rvz`
- `.wia`
- `.wbfs`

### How to use

1. Drag one or more supported source files into the drop zone.
2. Choose the target format using the format selector.
3. If using `RVZ`, choose compression type and level.
4. Click `Convert`.

---

## CSO / ZSO Mode

### What it does

Compress PSP ISO files to CSO/ZSO, or decompress CSO/ZSO files back to ISO.

### Supported inputs

- `ISO` when compressing
- `.cso` / `.zso` when decompressing

### How to use

1. Enable or disable `Decompress` depending on your goal.
2. Drag files into the drop zone.
3. If compressing, choose a compression level.
4. Click `Compress` or `Decompress`.

---

## Patch ROM Mode

### What it does

Apply XDelta patches to ROM files.

### Supported files

- ROM formats: `.bin`, `.iso`, `.sfc`, `.smc`, `.gba`, `.nds`, `.z64`, `.n64`
- Patch formats: `.xdelta`, `.xdelta3`, `.patch`, `.ips`, `.bps`

### How to use

1. Select the ROM file.
2. Select the patch file.
3. Confirm the detected patch format.
4. Choose an output file location.
5. Click `Apply Patch`.

### Notes

- IPS/BPS patching is not fully integrated yet.
- XDelta patching is supported with `xdelta3`.

---

## Tool Status

The Tool Status view shows which helper binaries are installed and available.

If a tool is missing, MacMan offers installation or build guidance.

---

## Best practices

- For BIN/CUE -> CHD, always choose the `.cue` file rather than `.bin` alone.
- For CHD extraction, choose `Bin/Cue` when you need the original track layout, or `ISO` for a single disc image.
- Use the output folder selector to keep converted files organized.

---

## Troubleshooting

- If a conversion fails, check the log output inside the current view.
- Make sure the required tool is installed via the Tool Status page.
- If you need `.cue` + `.bin`, use the CHD extractor and choose `Bin/Cue`.
