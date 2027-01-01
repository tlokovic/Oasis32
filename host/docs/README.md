# Host & Public Documentation (`host/docs/`)

## On-System Reference Manual (ASCII)

The user- and programmer-facing reference documentation lives in
[`o32/helpfiles/`](../../o32/helpfiles/) as 80-column plain ASCII `.txt`
files—designed to be read identically on GitHub and directly on Oasis32 via
`help`:

- **Start here:** [`o32/helpfiles/toc.txt`](../../o32/helpfiles/toc.txt) — Table of contents for all on-system topics
- **DOS & Commands:** [`commands.txt`](../../o32/helpfiles/commands.txt), [`dos.txt`](../../o32/helpfiles/dos.txt), [`dos-abi.txt`](../../o32/helpfiles/dos-abi.txt)
- **Architecture & Hardware Model:** [`arch.txt`](../../o32/helpfiles/arch.txt), [`memmap.txt`](../../o32/helpfiles/memmap.txt), [`boot.txt`](../../o32/helpfiles/boot.txt), [`video.txt`](../../o32/helpfiles/video.txt), [`cp437.txt`](../../o32/helpfiles/cp437.txt)
- **BIOS ABI (`ecall`):** [`bios.txt`](../../o32/helpfiles/bios.txt) and per-block references (`bios-sys.txt`, `bios-serial.txt`, `bios-video.txt`, `bios-input.txt`, `bios-disk.txt`, `bios-time.txt`, `bios-audio.txt`, `bios-led.txt`, `bios-text.txt`)
- **Formats, Protocols & Libraries:** [`boot-format.txt`](../../o32/helpfiles/boot-format.txt), [`exe-format.txt`](../../o32/helpfiles/exe-format.txt), [`oafs-format.txt`](../../o32/helpfiles/oafs-format.txt), [`oafs-api.txt`](../../o32/helpfiles/oafs-api.txt), [`oaxf-protocol.txt`](../../o32/helpfiles/oaxf-protocol.txt), [`oaxf-api.txt`](../../o32/helpfiles/oaxf-api.txt), [`paths.txt`](../../o32/helpfiles/paths.txt), [`paths-api.txt`](../../o32/helpfiles/paths-api.txt), [`font-format.txt`](../../o32/helpfiles/font-format.txt)

## Host Tooling Guides (Markdown)

- [`host/docs/Building.md`](Building.md) — Host-side `.cq` / Midway CLI builds, DOS install-bundle packaging, and `host/tools/oaxf_*.py` serial transfer tools
- [`host/docs/OasisTerm.md`](OasisTerm.md) — Host desktop CP437 serial console (`host/tools/oasis_term.py`), auto-discovered **Build & Send**, drag-and-drop OAXF send, auto-receive, and TCP proxy usage
- [`host/docs/Testing.md`](Testing.md) — `o32/hw_test` bare-metal test image, hierarchical `.cq` test suites, and `run_all_tests.py` / `run_self_host.py` host gates

## Internal Architecture Documentation (`host/docs/internal/`)

- [`host/docs/internal/README.md`](internal/README.md) — Hardware, boot behavior, execution model, video architecture, and internal memory map

## Speculative & Future Design Notes (`host/docs/future/`)

- [`host/docs/future/DigitalAudio.md`](future/DigitalAudio.md) — Digital PCM audio BIOS ABI and `.wav`/`.pcm` format proposal
- [`host/docs/future/ImageFormats.md`](future/ImageFormats.md) — 1bpp image format options (`.bmp`, `.pbm`, bespoke)
- [`host/docs/future/img-format.txt`](future/img-format.txt) — Speculative `.img` 1bpp binary format draft
- [`host/docs/future/pcm-format.txt`](future/pcm-format.txt) — Speculative `.pcm` 8-bit audio binary format draft

*(For active engineering tasks and backlog tracking, see [`TASKS.md`](../../TASKS.md).)*
