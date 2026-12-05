# Oasis32 Custom Font Format (`.font`)

**Binary Specification for Oasis32 8×8 Monochrome Font Files**

A `.font` file stores a complete 256-glyph, 8×8-pixel monochrome font matching the exact in-memory layout of Oasis32's programmable `FONT_RAM` (`VIDEO_FONT_RAM_BASE = 0x2007_B600`, `2,048` bytes; see `docs/ProgrammersReference.md §5.3`).

---

## 1. File Layout

A `.font` v1 file has a fixed total size of **`2,056` bytes** (`0x0808`), consisting of an 8-byte little-endian header immediately followed by the 2,048-byte raw glyph table:

| Offset | Size (Bytes) | Type | Constant (`lib/font/include/font_format.h`) | Value / Description |
| :---: | :---: | :---: | :--- | :--- |
| `+0x00` | `4` | `uint32_t` | `FONT_HEADER_OFF_MAGIC` | Magic word: ASCII `"FONT"` = `0x544E_4F46` little-endian (`'F'`, `'O'`, `'N'`, `'T'` in byte order). |
| `+0x04` | `1` | `uint8_t` | `FONT_HEADER_OFF_VERSION` | Format version: `1` (`FONT_FORMAT_VERSION`). |
| `+0x05` | `3` | `uint8_t[3]` | `FONT_HEADER_OFF_RESERVED` | Reserved for future use; must be `0x00, 0x00, 0x00` in v1. |
| `+0x08` | `2,048` | `uint8_t[2048]` | `FONT_HEADER_OFF_DATA` | Raw 256-glyph × 8-byte font table (identical to `FONT_RAM`). |

Because the header is 8 bytes, the glyph payload starts on a 4-byte-aligned boundary (`+0x08`) and can be copied directly into `VIDEO_FONT_RAM_BASE` using 32-bit word loads and stores (`512` words).

---

## 2. Glyph Table Encoding (`+0x08..+0x0807`)

The 2,048-byte glyph payload is stored in **glyph-major order**, matching `FONT_RAM` (`docs/ProgrammersReference.md §5.3`) byte-for-byte:

* **Glyph addressing:** For glyph index `ch` (`0x00`–`0xFF`) and pixel row `row` (`0` = top scanline, `7` = bottom scanline):
  * File offset: `8 + (ch << 3) + row`
  * `FONT_RAM` address: `VIDEO_FONT_RAM_BASE + (ch << 3) + row`
* **Bit order (LSB-left):** Within each row byte, **bit `0` (`0x01`) is the leftmost pixel** (`col = 0`) and **bit `7` (`0x80`) is the rightmost pixel** (`col = 7`).
* **Pixel polarity:** `1` = lit (white in normal polarity), `0` = unlit/transparent.
* **Glyph `0x00` note:** By BIOS convention, glyph `0x00` is all zeros (`0x00`) so zero-filled cells in `TEXT_BUF` remain transparent over `FRAMEBUF` and behind-text sprites. `.font` files may store arbitrary pixels in all 256 glyph slots (including `0x00`), though non-zero pixels in `0x00` will appear across blank text cells.

---

## 3. Validation Rules

A reader validating a `.font` v1 buffer (`buf`, `len`) **must** reject the file unless all of the following hold:

1. `buf != NULL`
2. `len == 2056` (`FONT_FILE_SIZE`)
3. Bytes `[0..3]` equal `"FONT"` (`0x544E_4F46` little-endian)
4. Byte `[4]` (`version`) equals `1` (`FONT_FORMAT_VERSION`)
5. Bytes `[5..7]` (`reserved`) are all `0`

Loaders should validate the complete header and file size **before** modifying `VIDEO_FONT_RAM_BASE` so a corrupt or truncated file never leaves the display in a half-loaded state.

---

## 4. Shared Library & DOS Tools

* **`lib/font/` (`oasis32_font`):** Provides `font_format.h` (pure `#define` constants safe for `.S` assembly) and pure buffer helpers (`font_validate_buf`, `font_write_header`).
* **`/dos/bin/font` (`disks/dos/install/font/`):**
  * `font <file>` — validates `<file>` and loads its 2,048-byte glyph table into `FONT_RAM`.
  * `font --reset` — restores the BIOS default IBM CP437 font via `BIOS_VIDEO_RESET_FONT`.
* **`/dos/bin/fontedit` (`disks/dos/install/fontedit/`):**
  * Interactive 80×60 font editor that edits live in `FONT_RAM` alongside a read-only BIOS reference glyph view and scrollable sample-text pane, saving changes in `.font` v1 format.
