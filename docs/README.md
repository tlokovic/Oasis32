# Public Documentation (`docs/`)

## On-System Reference Manual (ASCII)

The user- and programmer-facing reference documentation lives in [`docs/helpfiles/`](helpfiles/) as 80-column plain ASCII `.txt` files—designed to be read identically on GitHub and directly on Oasis32 via `help`:

- **Start here:** [`docs/helpfiles/toc.txt`](helpfiles/toc.txt) — Table of contents for all on-system topics
- **DOS & Commands:** [`commands.txt`](helpfiles/commands.txt), [`dos.txt`](helpfiles/dos.txt), [`dos-abi.txt`](helpfiles/dos-abi.txt)
- **Architecture & Hardware Model:** [`arch.txt`](helpfiles/arch.txt), [`memmap.txt`](helpfiles/memmap.txt), [`boot.txt`](helpfiles/boot.txt), [`video.txt`](helpfiles/video.txt), [`cp437.txt`](helpfiles/cp437.txt)
- **BIOS ABI (`ecall`):** [`bios.txt`](helpfiles/bios.txt) (overview & quick-reference card) and per-block references (`bios-sys.txt`, `bios-serial.txt`, `bios-video.txt`, `bios-input.txt`, `bios-sd.txt`, `bios-time.txt`, `bios-audio.txt`, `bios-led.txt`, `bios-text.txt`)
- **Formats, Protocols & Libraries:** [`boot-format.txt`](helpfiles/boot-format.txt), [`exe-format.txt`](helpfiles/exe-format.txt), [`oafs-format.txt`](helpfiles/oafs-format.txt), [`oafs-api.txt`](helpfiles/oafs-api.txt), [`oaxf-protocol.txt`](helpfiles/oaxf-protocol.txt), [`oaxf-api.txt`](helpfiles/oaxf-api.txt), [`paths.txt`](helpfiles/paths.txt), [`paths-api.txt`](helpfiles/paths-api.txt), [`font-format.txt`](helpfiles/font-format.txt)

## Host Tooling & Project Design Docs (Markdown)

- [`docs/Building.md`](Building.md) — Host-side cross-compiling, CMake/CLI builds, DOS install-bundle packaging, and `tools/oaxf_*.py` serial transfer tools
- [`docs/OasisTerm.md`](OasisTerm.md) — Host desktop CP437 serial console (`tools/oasis_term.py`), drag-and-drop OAXF send, auto-receive, and CMake TCP proxy usage
- [`docs/FutureWork.md`](FutureWork.md) — Cleanup roadmap, testing milestones, and upcoming features
- [`docs/SelfHosting.md`](SelfHosting.md) — Self-hosting roadmap and architecture notes
- [`docs/Subprocess.md`](Subprocess.md) — DOS scripting, chaining, and subprocess design options
- [`docs/DigitalAudio.md`](DigitalAudio.md) — Digital PCM audio BIOS ABI and `.wav` format proposal
- [`docs/ImageFormats.md`](ImageFormats.md) — 1bpp image format options (`.bmp`, `.pbm`, bespoke)
