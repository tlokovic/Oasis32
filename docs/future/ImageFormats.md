# Oasis32 1bpp Image Format Options

**Status:** Design notes (not yet implemented).  
**Related:** [`docs/helpfiles/video.txt`](../helpfiles/video.txt), [`docs/future/DigitalAudio.md`](DigitalAudio.md)

---

## 1. Oasis32 Native Framebuffer Layout

Oasis32's bitmap framebuffer (`FRAMEBUF`, `VIDEO_FRAMEBUF_BASE = 0x2007_2000`; `docs/helpfiles/video.txt`) has the following native geometry:

- **Resolution:** `640 × 480` pixels (`38,400` bytes = `9,600` 32-bit words).
- **Row order:** Top-to-bottom (`y = 0` at top, `y = 479` at bottom), `80` bytes per scanline, zero row padding.
- **Bit order:** **LSB-left** (bit `0` = leftmost pixel, bit `7` = rightmost pixel).
- **Polarity:** `1` = white (lit), `0` = black (dark).

Any standard 1bpp format can be converted to Oasis32's native byte format at load time using a single **256-byte lookup table** (`rev8[b]` for MSB-left → LSB-left, or `~rev8[b]` if polarity is also inverted)—making conversion a 1-instruction `lbu` per byte (~38,400 iterations ≈ < 1 ms at 126 MHz).

---

## 2. Option 1: 1bpp Uncompressed Windows BMP (`.bmp`)

A strict subset of standard Windows BMP (`BITMAPFILEHEADER` + `BITMAPINFOHEADER`, `biBitCount = 1`, `biCompression = 0` / `BI_RGB`):

### Binary Layout (Little-Endian)
1. **`BITMAPFILEHEADER` (14 bytes, offsets `0x00..0x0D`):**
   - `+0x00` (2 B): `"BM"` (`0x4D42` LE)
   - `+0x02` (4 B, unaligned `uint32_t`): total file size in bytes
   - `+0x0A` (4 B, unaligned `uint32_t`): `bfOffBits` — byte offset where pixel data begins (typically `62` = `14 + 40 + 8`, though readers should honor `bfOffBits` rather than hardcoding `62`)
2. **`BITMAPINFOHEADER` (40 bytes, offsets `0x0E..0x35`):**
   - `+0x0E` (4 B): `biSize >= 40`
   - `+0x12` (4 B, `int32_t`): `biWidth` (`> 0`, e.g., `640`)
   - `+0x16` (4 B, `int32_t`): `biHeight` (`> 0` = **bottom-to-top** rows; `< 0` = **top-to-bottom** rows, height = `|biHeight|`)
   - `+0x1A` (2 B): `biPlanes == 1`
   - `+0x1C` (2 B): `biBitCount == 1`
   - `+0x1E` (4 B): `biCompression == 0` (`BI_RGB`, uncompressed)
3. **Color Table (8 bytes at `0x0E + biSize`):**
   - Two 4-byte `BGRA` entries (`entry[0]` for pixel bit `0`, `entry[1]` for pixel bit `1`).
   - Check luminance of `entry[0]` vs. `entry[1]`: if `entry[0]` is brighter than `entry[1]`, bit `0` is white (use `~rev8[b]`); otherwise bit `1` is white (use `rev8[b]`).
4. **Pixel Data (starting at `bfOffBits`):**
   - **Row stride:** `((width + 31) / 32) * 4` bytes (padded to a 4-byte boundary; for `640` px, stride is `80` bytes—exact match).
   - **Bit order:** **MSB-left** (bit `7` = leftmost pixel).
   - **Row order:** Bottom-to-top when `biHeight > 0` (write row `0` of file into scanline `height - 1` of `FRAMEBUF` and decrement `y`).

*(Note: Because `BITMAPFILEHEADER` is 14 bytes, 32-bit fields at `+0x02`, `+0x0A`, `+0x0E`, `+0x12`, `+0x16`, `+0x1E` are only 2-byte aligned! On RV32, read them with halfword/byte loads—or read the header into a 2-byte-offset buffer so `0x0E` lands on a 4-byte boundary—to avoid alignment traps.)*

### Host Creation
- **Windows:** MS Paint (Save As → Monochrome Bitmap), Pillow, ImageMagick, GIMP.
- **CLI (ImageMagick / Pillow):**
  ```sh
  magick input.png -resize 640x480! -monochrome -type bilevel BMP3:out.bmp
  ```

---

## 3. Option 2: Netpbm Binary PBM (`.pbm`, `"P4"`)

The simplest standard 1bpp image format in existence:

### Binary Layout
- **ASCII Header:**
  ```text
  P4
  # optional comment lines starting with '#'
  640 480
  ```
  Magic `"P4"`, followed by ASCII whitespace, decimal `width`, ASCII whitespace, decimal `height`, and a **single** whitespace byte (typically `\n`).
- **Pixel Data (immediately after the single whitespace byte):**
  - `ceil(width / 8) * height` raw bytes (`38,400` bytes for `640 × 480`).
  - **Row order:** **Top-to-bottom** (streams linearly straight into `FRAMEBUF`).
  - **Row padding:** Byte-aligned only (no 4-byte padding).
  - **Bit order:** **MSB-left** (bit `7` = leftmost pixel).
  - **Polarity:** **Inverted** (`1` = black, `0` = white) — handled in one lookup via `~rev8[b]`.

### Host Creation
- Supported by GIMP, ImageMagick, Python Pillow, `ffmpeg`, and IrfanView (less native to Windows Explorer / MS Paint than `.bmp`):
  ```sh
  magick input.png -resize 640x480! -monochrome out.pbm
  ```

---

## 4. Option 3: Bespoke Native Format (For Comparison)

A tiny Oasis32-specific format (e.g., 16-byte header: `magic`, `version`, `width`, `height`, `flags` + raw **LSB-left**, `1 = white`, top-to-bottom bytes) would allow `oafs_file_read` straight into `FRAMEBUF` with zero conversion and zero header parsing. However, it requires a custom host-side Python script to create or preview images on a PC, giving up the convenience of standard image tools.

---

## 5. Side-by-Side Comparison

| Property | 1bpp `.bmp` (`BI_RGB`) | Binary `.pbm` (`P4`) | Bespoke Native |
| :--- | :--- | :--- | :--- |
| **Host PC usability** | **Best** (Explorer previews, MS Paint, everything) | Good (GIMP, ImageMagick, Pillow) | Requires custom script |
| **Header parsing** | Fixed binary fields (watch 2-byte alignment on `+0x0E`+) | ~25 lines ASCII decimal + `#` comment skip | Trivial (16-byte struct) |
| **Row order** | Usually bottom-to-top (`biHeight > 0`) | **Top-to-bottom** (linear stream) | **Top-to-bottom** |
| **Bit order / polarity** | MSB-left; check 2-entry palette (`rev8` or `~rev8`) | MSB-left, `1 = black` (always `~rev8`) | Native LSB-left, `1 = white` |
| **Arbitrary sizes** | Yes (4-byte row pad) | Yes (1-byte row pad) | Yes |
| **Retro vibe** | Classic early-90s DOS / Windows | Classic Unix / workstation | Custom homebrew |

### Recommendation
- **If host-side convenience is priority #1:** Standardize on **1bpp uncompressed `.bmp`**—it opens and saves natively everywhere on Windows/macOS/Linux, and the parser + 256-byte `rev8` LUT is still under ~1 KB of RV32 assembly.
- **If minimal bare-metal simplicity is priority #1:** Use **`.pbm` (`P4`)**—top-to-bottom streaming with a single `~rev8` LUT and zero alignment/palette quirks.
- Because both share the exact same 256-byte `rev8` bit-reversal table, an Oasis32 image viewer (`view <file>`) can even auto-detect `"BM"` vs. `"P4"` and support both with minimal extra code.
