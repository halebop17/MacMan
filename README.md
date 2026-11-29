# MacMan

The easy way to convert and check ROMs and disc images on the Mac.

Drop your games onto MacMan. It works out what each one is, picks the best format, converts it, and checks the result before anything else happens. No settings to learn first.

## What it does

- **Convert.** Drop files, folders or zip/7z/rar archives. Each game shows up as one row: the system, the format it's in, the format it becomes and roughly how much space you save. Press one button.
  - PS1, Saturn, Sega CD, Dreamcast, PS2 and PSP → **CHD**
  - GameCube and Wii → **RVZ** (or WBFS for a real Wii)
  - PSP for a real PSP → **CSO**, PS2 for Open PS2 Loader → **ZSO**
  - Switch NSP/XCI → **NSZ/XCZ**, Wii U WUD → **WUX**
  - 3DS (decrypted .3ds, .cci, .cxi, .cia, .3dsx) → **Z3DS** for Azahar
  - Wii U game folders (with their update and DLC) → **WUA** for Cemu
  - Already-compressed files can be turned back into ISO, BIN/CUE, GDI, NSP, XCI or WUD.
- **Check.** Compare your games against your No-Intro and Redump DATs and see which are perfect, misnamed, duplicated, damaged or missing. Fix names in one click.
- **Organize.** Point MacMan at a messy folder and get a clean library on your Mac, an SD card or a USB drive, laid out for ES-DE, EmuDeck, RetroDECK, Batocera, ROCKNIX, RetroArch, MiSTer, Analogue Pocket, Onion OS, spruce, MinUI, a modded Wii or a PS2 with OPL. One copy per game, in your preferred region.
- **Advanced tools.** The individual converters (CHD, RVZ, WBFS, NKit, CSO, ECM, Wii U, PS4 PKG, Switch NSZ, Patch) with every option, tucked away in the sidebar.

## Safe by design

- Every file is written to a hidden temporary file first and only saved once it is complete. Cancelling or quitting never leaves a half-written file behind.
- Compressed files are verified before they're saved (CHD, RVZ, CSO and NSZ are read back in full).
- Your originals are kept. If you turn on **Move originals to the Trash** in Options, they only go to the Trash after the new file has verified.
- MacMan checks there's enough free space before it starts.

## Requirements

- macOS 14 or later
- Helper tools install themselves when needed. **Settings › Systems** shows what's ready per system and installs what's missing with one click.
  - CHD needs `chdman` (installed via Homebrew).
  - GameCube and Wii need Dolphin (MacMan uses the `dolphin-tool` inside it).
  - Wii U needs Java.
  - Switch needs an Apple Silicon Mac and your own `prod.keys`.
- `maxcso`, `wit` and `ecm` ship inside MacMan.

MacMan never includes, downloads or uploads keys. Point it at your own files once in **Settings › Keys**; only their location is remembered.

## Using MacMan

### Convert

1. Drop games onto the window, or click **choose files**.
2. Check the list. Where a system has more than one good format (for example RVZ or WBFS for Wii), the format is a small menu on the row. MacMan remembers your pick for that system.
3. Press **Convert**.

You can close the window while it works. Progress shows on the Dock icon and you get a notification when it's done. Multi-disc games get an `.m3u` playlist automatically. **Export report** saves a CSV of what was converted and how much space was saved.

**Options** has the only settings you might want:

- **Compression**: *Works everywhere* (default) or *Smallest* (zstd; a few older emulators can't read it).
- **Save new files**: next to the originals (default) or in a folder you choose.
- **Move originals to the Trash**: off by default.
- **If the file already exists**: replace only if broken (default), skip, keep both, or replace.

### Check

1. Download DAT files from [Redump](http://redump.org/downloads/) (disc games) or [No-Intro](https://datomatic.no-intro.org/) (cartridge games). They're lists of every known good copy of each game; they contain no games.
2. Choose a DAT in Check, then drop your games.

MacMan shows how many files are verified, have the wrong name, or aren't in the DAT. Looking inside compressed files (CHD, RVZ, CSO) is coming in a later update.

### Organize

1. Drop the folder with your games. MacMan shows what it found per system.
2. Choose where the library goes (connected SD cards and USB drives are listed) and what it's for.
3. Review the plan: what each system becomes, what's left out and why, and whether it fits. **Customise…** sets region order, versions and letter folders.
4. Press **Organize**. Your originals are never moved or changed.

Save your choices as a **preset** to reuse them.

### Automation

- **Finder:** right-click files or folders for **Compress with MacMan** or **Check with MacMan**. Dropping files on the Dock icon adds them to Convert.
- **Quick Look:** press Space on a CHD, RVZ, CSO, NSZ, WBFS, Z3DS or similar file to see what it is.
- **Watch folders** (Settings › Automation): new games that land in a folder are converted, or organized with a preset, while MacMan is open.
- **Shortcuts:** Convert Games, Check Games and Organize Games actions.
- **Spotlight:** converted, organized and verified games show up with their system and format.

### Advanced tools

Open **Advanced tools** in the sidebar for the individual converters and all their options: disc type and hunk size for CHD, RVZ compression levels, FAT32 splitting for WBFS, NKit, ECM, Wii U extract and decrypt, PS4 PKG building, Switch NSZ options and ROM patching (IPS, IPS32, BPS, UPS, PPF, APS and XDelta; all but XDelta are built in).

## Troubleshooting

- **A row says a tool is missing.** Click its Install button, or open **Settings › Systems**.
- **A game didn't convert.** Click the message on its row to see the tool's output. Your original is untouched.
- **A PS2 game made with MacMan doesn't boot.** A few small PS2 DVD games fit on a CD and are detected as CD. Use **Advanced tools › CHD** and set Disc type to DVD.
- **Switch games need keys.** Choose your `prod.keys` in **Settings › Keys**. Switch support needs an Apple Silicon Mac.
- **PS4 PKG on Apple Silicon** needs Rosetta 2: `softwareupdate --install-rosetta --agree-to-license`.
- **NKit** needs Mono (`brew install mono`) and the NKit tools in `~/Library/Application Support/MacMan/bin/`.

---

## License

MacMan is open source under the [MIT License](LICENSE).

MacMan bundles a few helper tools (`wit`, `ecm`/`unecm`, `maxcso`) that keep their own licenses. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). All other tools are installed separately and are not part of MacMan.
