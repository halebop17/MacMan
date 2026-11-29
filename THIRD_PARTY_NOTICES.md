# Third-party notices

MacMan's own code is MIT-licensed (see `LICENSE`). MacMan compiles in the zstd and ZArchive libraries (below), and also ships the following separate programs, unmodified, in `MacMan.app/Contents/Resources/Binaries` (source tree: `MacMan/Resources/Binaries`). MacMan runs them as separate processes; each stays under its own license.

Other tools MacMan can use (chdman, dolphin-tool, xdelta3, nsz, JWUDTool, NKit, PkgTool and others) are not shipped with MacMan. Users install them separately, under those projects' own licenses.

---

## wit — Wiimms ISO Tools

- **Version shipped:** v3.05a r8638 (macOS x86_64 build)
- **Copyright:** Dirk Clemens (Wiimm)
- **License:** GNU General Public License v2.0, see [`LICENSES/GPL-2.0.txt`](LICENSES/GPL-2.0.txt)
- **Source:** https://github.com/Wiimm/wiimms-iso-tools

The complete source code for the exact version shipped is available from the link above, and is attached to each MacMan release that bundles it.

---

## ecm / unecm — Error Code Modeler

- **Version shipped:** v1.0, 64-bit version
- **Copyright:** © 2002 Neill Corlett; 64-bit version © 2010 Michele Santullo
- **License:** GNU General Public License v2.0, see [`LICENSES/GPL-2.0.txt`](LICENSES/GPL-2.0.txt)
- **Source:** attached to each MacMan release that bundles it.

---

## maxcso

- **Version shipped:** v1.13.0
- **Copyright:** © Unknown W. Brackets and contributors
- **License:** ISC
- **Source:** https://github.com/unknownbrackets/maxcso

```
Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
```

---

## zstd (Zstandard)

- **Version included:** 1.5.7, compiled into MacMan from source (`MacMan/Vendor/zstd`), used for Azahar's compressed 3DS format (Z3DS)
- **Copyright:** © Meta Platforms, Inc. and affiliates
- **License:** BSD (zstd is dual-licensed BSD or GPL-2.0; MacMan uses it under the BSD license)
- **Source:** https://github.com/facebook/zstd

```
BSD License

For Zstandard software

Copyright (c) Meta Platforms, Inc. and affiliates. All rights reserved.

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

 * Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

 * Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

 * Neither the name Facebook, nor Meta, nor the names of its contributors may
   be used to endorse or promote products derived from this software without
   specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

---

## ZArchive

- **Version included:** ZArchive commit: 965b66c8d67b6b7e30fd63b3b75aa91a99ff303b, compiled into MacMan from source (`MacMan/Vendor/zarchive`), used to write Cemu's Wii U archives (WUA)
- **Copyright:** © 2022 Exzap
- **License:** MIT No Attribution
- **Source:** https://github.com/Exzap/ZArchive

```
MIT No Attribution

Copyright 2022 Exzap

Permission is hereby granted, free of charge, to any person obtaining a copy of this
software and associated documentation files (the "Software"), to deal in the Software
without restriction, including without limitation the rights to use, copy, modify,
merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```
