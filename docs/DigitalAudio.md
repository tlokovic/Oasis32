# Oasis32 Digital PCM Audio — BIOS ABI & File Format Proposal

**Status:** Design proposal (not yet implemented).  
**Related:** [`docs/helpfiles/bios-audio.txt`](helpfiles/bios-audio.txt), [`docs/FutureWork.md`](FutureWork.md)

---

## 1. Overview & Hardware Feasibility

Oasis32's piezo buzzer is wired to **GP22 (`PWM3 A`)** (`internal/docs/Hardware.md`). Currently, `BIOS_AUDIO_TONE` (`a7 = 0x60`) configures `PWM3` at a 1 MHz tick (`DIV = 126.0`) and varies `TOP` to generate a single 50%-duty square wave (`16..20,000 Hz`).

With **zero hardware changes**, the same `PWM3` slice can operate as an **8-bit PWM DAC** for digital PCM audio:

- **PWM Carrier:** Configure `PWM3` with `DIV = 1.0`, `TOP = 255` (`126 MHz / 256 ≈ 492.2 kHz`). Because 492 kHz is far above human hearing (20 kHz) and above the piezo's mechanical response, the piezo element acts as a natural mechanical low-pass filter.
- **Direct 8-Bit Duty Cycle:** Writing an unsigned 8-bit PCM sample (`0..255`, silence = `128`) as a zero-extended 16-bit halfword (`0x0000..0x00FF`) into `PWM_CH3_CC` sets the instantaneous duty cycle (`0%..100%`) directly—no bit shifting or signed-to-unsigned conversion required.
- **Zero-Jitter Ping-Pong 16-Bit DMA (`~86 Hz` Refill ISR at `22 kHz`):**
  - `PWM_CH3_CC` is a 32-bit APB register (Channel A occupies bits `[15:0]`). Narrow 8-bit DMA writes replicate the byte across all four lanes (`0x42` → `0x4242_4242`, putting `0x4242` into `CC` instead of `0x0042`), whereas **16-bit halfword DMA** (`DATA_SIZE = SIZE_HALFWORD`) writes `0x0000..0x00FF` cleanly into bits `[15:0]`.
  - To keep user buffers and the streaming ring buffer compact (8-bit `.wav` bytes) while achieving **0.000 µs hardware sample jitter**, the BIOS maintains a small **2 × 256-halfword (`1 KB`) ping-pong DMA buffer** in USB DPRAM (`0x5010_0000+`):
    ```text
    8-bit source (user PCM_PLAY buf OR BIOS 8-bit ring buf)
          |
          |  DMA IRQ fires once every 256 samples (~86 Hz @ 22 kHz):
          |  widens 256 bytes -> 256 halfwords (lbu + sh) into idle half
          v
    [ Half A: 256 x u16 ]  <-- DMA CH2 (16-bit, DMA_TIMER0) --> PWM_CH3_CC
    [ Half B: 256 x u16 ]      (chains A <-> B, immune to UART1/ecall jitter)
    ```
  - **Arbitrary Sample Rates via `DMA_TIMER0`:** With `X = 1` and a single `divu` (`Y = 126,000,000 / sample_rate_hz`), **every sample rate from `2,000 Hz` to `48,000 Hz`** fits in 16-bit `Y` with `< 0.01%` pitch error:

| Sample Rate | `Y = 126,000,000 / f_s` | Actual Rate | Pitch Error | SD Bandwidth (`OAFS` ≈ 700–950 KB/s) | Fits in 384 KB DOS RAM |
| ---: | ---: | ---: | ---: | ---: | ---: |
| `8,000 Hz` | `15,750` | `8,000.00 Hz` | `0.000%` | `8.0 KB/s` (~1%) | `~49 s` |
| `11,025 Hz` | `11,429` | `11,024.59 Hz` | `-0.004%` | `11.0 KB/s` (~1.5%) | `~36 s` |
| `16,000 Hz` | `7,875` | `16,000.00 Hz` | `0.000%` | `16.0 KB/s` (~2%) | `~24 s` |
| `22,050 Hz` | `5,714` | `22,051.10 Hz` | `+0.005%` | `22.1 KB/s` (~3%) | `~18 s` |
| `44,100 Hz` | `2,857` | `44,102.21 Hz` | `+0.005%` | `44.1 KB/s` (~6%) | `~9 s` |

Because supporting arbitrary sample rates costs only a range check and one `divu` (~5 instructions), the BIOS ABI should accept `sample_rate_hz` directly (e.g., `4,000..48,000 Hz`) rather than hardcoding a single rate.

### Acoustic Notes on a Bare Piezo
- Passive piezos resonate strongly around **2–4 kHz** and have weak bass below ~500–800 Hz. Digitized speech and multi-voice chiptunes/SFX work well; low-frequency music is quiet.
- Because there is no analog low-pass filter, lower sample rates (`8 kHz`, `11 kHz`) exhibit audible zero-order-hold imaging whine at `f_s`. **`22,050 Hz`** pushes that whine to ~18–22 kHz (essentially inaudible) and is the recommended sweet spot for SD streaming; **`16,000 Hz`** or **`11,025 Hz`** is the sweet spot for RAM-resident clips.

---

## 2. Proposed BIOS Audio ABI (`BIOS_BLK_AUDIO`, `0x60`–`0x6F`)

All new services live in the existing `BIOS_BLK_AUDIO` (`0x60`–`0x6F`) block and follow standard Oasis32 `ecall` conventions (`docs/helpfiles/bios.txt`).

### Mode Coexistence with `BIOS_AUDIO_TONE` (`0x60`)
`PWM3` is shared between square-wave tone mode and PCM mode:
- Calling `BIOS_AUDIO_TONE` (`0x60`) automatically stops any active PCM playback (one-shot or streaming) and reconfigures `PWM3` to tone mode (`DIV = 126.0`).
- Calling `BIOS_AUDIO_PCM_PLAY` or `BIOS_AUDIO_PCM_START` silences any active tone, stops any prior PCM playback, and reconfigures `PWM3` to 8-bit PWM-DAC mode (`DIV = 1.0`, `TOP = 255`).
- Boot handoff (`_start`) and `BIOS_AUDIO_PCM_STOP` silence `PWM3` (`CC = 0`).

### Proposed Service IDs

| `a7` | Service Constant | Inputs | Outputs | Mode |
| :---: | :--- | :--- | :--- | :---: |
| `0x60` | **`BIOS_AUDIO_TONE`** *(existing)* | `a0 = freq_hz` (`0`, `16..20000`) | `a0 = ERR_OK` or `ERR_INVALID_ARG` | NB |
| `0x61` | **`BIOS_AUDIO_PCM_PLAY`** *(one-shot)* | `a0 = buf_ptr`, `a1 = len`, `a2 = sample_rate_hz` | `a0 = ERR_OK` or `ERR_INVALID_ARG` | NB |
| `0x62` | **`BIOS_AUDIO_PCM_START`** *(streaming)* | `a0 = sample_rate_hz` | `a0 = ERR_OK` or `ERR_INVALID_ARG` | NB |
| `0x63` | **`BIOS_AUDIO_PCM_WRITE`** *(streaming)* | `a0 = buf_ptr`, `a1 = len` | `a0 = bytes_written` (`>= 0`) or `< 0` | NB |
| `0x64` | **`BIOS_AUDIO_PCM_STATUS`** | *(none)* | `a0 = state_flags`, `a1 = queued_or_remaining`, `a2 = free_bytes` | NB |
| `0x65` | **`BIOS_AUDIO_PCM_STOP`** | *(none)* | `a0 = ERR_OK` | NB |
| `0x66` | **`BIOS_AUDIO_SET_VOLUME`** | `a0 = vol` (`0..255`, `0` = mute, `255` = full) | `a0 = ERR_OK` or `ERR_INVALID_ARG` | NB |
| `0x67` | **`BIOS_AUDIO_GET_VOLUME`** | *(none)* | `a0 = vol` (`0..255`) | NB |

### Mode 1: One-Shot Buffer Playback (`BIOS_AUDIO_PCM_PLAY`, `0x61`)
Designed for sound effects and RAM-resident speech clips with **zero copying**:
- Validates `[buf_ptr, buf_ptr + len)` lies completely within Public RAM (`[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)`), `len > 0`, and `4000 <= sample_rate_hz <= 48000`.
- Starts ping-pong 16-bit DMA playback, widening `len` unsigned 8-bit samples directly from `buf_ptr` into the ping-pong halfword buffers 256 bytes at a time at `sample_rate_hz`, returning immediately (`ERR_OK`).
- When all `len` bytes have been played, playback stops automatically and `PWM_CH3_CC` is set to `0` (silent).
- **Caller contract:** The caller must keep `[buf_ptr, buf_ptr + len)` intact in RAM while playback is active (check completion via `BIOS_AUDIO_PCM_STATUS` or cancel via `BIOS_AUDIO_PCM_STOP`).

### Mode 2: Streaming Ring-Buffer Playback (`0x62`–`0x64`)
Designed for real-time software synths, multi-voice trackers, and streaming arbitrarily long `.wav` files off `OAFS`:
- **`BIOS_AUDIO_PCM_START` (`0x62`):** Validates `4000 <= sample_rate_hz <= 48000`, resets the BIOS internal PCM ring buffer (e.g., 2–4 KB), and starts paced playback. If the buffer underruns, the BIOS outputs silence (`128` mid-scale to avoid DC pop, or `0` after idle timeout) until more samples arrive, and sets an underrun sticky bit in `BIOS_AUDIO_PCM_STATUS`.
- **`BIOS_AUDIO_PCM_WRITE` (`0x63`):** Validates `[buf_ptr, buf_ptr + len)` in Public RAM. Copies up to `min(len, free_space)` unsigned 8-bit samples into the BIOS ring buffer and returns `a0 = bytes_written` (`0..len`, or `ERR_BUSY` if `free_space == 0`, or `ERR_INVALID_ARG` if streaming mode is not active).
- **`BIOS_AUDIO_PCM_STATUS` (`0x64`):** Non-blocking query valid in both modes:
  - `a0`: status bitmask (`AUDIO_PCM_ACTIVE`, `AUDIO_PCM_STREAMING`, `AUDIO_PCM_UNDERRUN`).
  - `a1`: bytes remaining (one-shot) or bytes currently queued in ring buffer (streaming).
  - `a2`: free bytes available to write in ring buffer (`0` in one-shot or idle mode).
- **`BIOS_AUDIO_PCM_STOP` (`0x65`):** Immediately halts DMA playback, clears the ring buffer, and silences `PWM3` (`CC = 0`).

### Master Volume Control (`0x66`–`0x67`)
A single BIOS-managed volume setting (`vol` in `0..255`, boot default `255`; `0` = mute) applies across both tone mode and PCM mode:

- **In `BIOS_AUDIO_TONE` mode:** Scale pulse width via `CC = (period * vol) >> 9` (`0%..50%` duty cycle). Lowering `vol` reduces loudness (and subtly shifts timbre toward a narrower pulse wave).
- **In PCM mode — Option A (Hardware `PWM_CH3_TOP` scaling, recommended for master volume):**
  - Keep 8-bit samples untouched (`CC` in `0..255`) and increase `TOP` (`TOP = (256 * 255 / vol) - 1`, capped so carrier stays ultrasonic, e.g., `TOP <= 4095` → `30.8 kHz` at ~6% volume; `vol == 0` silences PWM).
  - **Pros:** Works identically on zero-copy one-shot `PCM_PLAY` and streaming `PCM_WRITE`, takes effect immediately on already-queued audio with a single register write, and preserves full 8-bit sample resolution at low volumes.
  - **Trade-off:** Changing `TOP` shifts the DC baseline (`128 / (TOP + 1)`), so abrupt volume steps can produce a faint click (fine for a master volume setting; less ideal for rapid per-millisecond fade envelopes).
- **In PCM mode — Option B (Software midpoint scaling, streaming only):**
  - During the ring-buffer copy in `PCM_WRITE`: `out = 128 + (((sample - 128) * vol) >> 8)`.
  - **Pros:** Zero DC shift (click-free fades/envelopes).
  - **Trade-off:** Only affects newly written streaming samples (cannot scale zero-copy `PCM_PLAY`), and quiet volumes lose effective bit depth.

### Optional Future Enhancement: 2× Linear Interpolation
If desired later, a flags bit (e.g., `AUDIO_PCM_FLAG_INTERP2X` in `a1` of `PCM_START`) can emit `(prev + cur) >> 1` halfway between samples at `2 * sample_rate_hz`—allowing `11,025 Hz` RAM clips to play with `22,050 Hz` ZOH roll-off at half the RAM cost.

---

## 3. Recommended On-Disk Audio Format (`.wav` PCM Subset)

Rather than inventing a bespoke audio container, Oasis32 adopts a strict, minimal subset of **RIFF WAVE (`.wav`)**:

- **Native little-endian:** Matches RISC-V `lw`/`lhu` directly.
- **Native sample encoding:** By the WAV specification, 8-bit PCM is **unsigned (`0..255`, silence = `128`)**, feeding straight into `BIOS_AUDIO_PCM_PLAY` / `BIOS_AUDIO_PCM_WRITE` with zero conversion.
- **Universal host tooling:** Created effortlessly with Audacity, `ffmpeg`, `sox`, or Python's built-in `wave` module.

### Required `.wav` Subset Rules
A compliant Oasis32 `.wav` file must satisfy:
1. **RIFF Header (12 bytes at offset `0x00`):**
   - `+0x00` (4 B): `"RIFF"` (`0x4646_4952` LE)
   - `+0x04` (4 B): `riff_size` (`file_size - 8`)
   - `+0x08` (4 B): `"WAVE"` (`0x4556_4157` LE)
2. **Chunk Walk (starting at offset `0x0C`):**
   - Each chunk has an 8-byte header: `chunk_id` (4 B ASCII) + `chunk_size` (4 B `uint32_t` LE), followed by `chunk_size` payload bytes (padded by 1 byte if `chunk_size` is odd).
   - Readers **must** skip unrecognized chunks (such as `"LIST"`, `"INFO"`, `"JUNK"`, `"fact"`) rather than hardcoding data at offset `44`.
3. **`"fmt "` Chunk (`chunk_size >= 16`):**
   - `+0x00` (`uint16_t`): `audio_format == 1` (uncompressed PCM)
   - `+0x02` (`uint16_t`): `num_channels == 1` (mono)
   - `+0x04` (`uint32_t`): `sample_rate` in `4,000..48,000` Hz (`11,025`, `16,000`, or `22,050` Hz recommended)
   - `+0x0E` (`uint16_t`): `bits_per_sample == 8` (unsigned 8-bit)
4. **`"data"` Chunk:**
   - Contains `chunk_size` raw unsigned 8-bit PCM samples (`0..255`), streamable directly in 496-byte `OAFS` chunks to `BIOS_AUDIO_PCM_WRITE` (or loaded into RAM for `BIOS_AUDIO_PCM_PLAY`).

### Creating Compatible `.wav` Files on a Host PC
```sh
# 22.05 kHz 8-bit unsigned mono (recommended for SD streaming)
ffmpeg -i input.mp3 -ac 1 -ar 22050 -acodec pcm_u8 -fflags +bitexact out.wav

# 11.025 kHz 8-bit unsigned mono (compact for RAM-resident clips)
ffmpeg -i input.mp3 -ac 1 -ar 11025 -acodec pcm_u8 -fflags +bitexact out_11k.wav
```
*(In Audacity: Tracks → Mix → Mix Stereo Down to Mono, set Project Rate to 22050 or 11025 Hz, File → Export Audio → WAV → Unsigned 8-bit PCM.)*

### Alternative Considered: Sun/NeXT `.au`
`.au` has a fixed 24-byte header (no chunk loop), but uses big-endian header fields and signed 8-bit PCM (`^ 0x80` per sample) or µ-law, and has weaker native tooling on Windows. `.wav` is a better overall fit for Oasis32.

---

## 4. Open Implementation Questions (BIOS Internals)

Before implementing in `internal/bios/`:
1. **DMA channel & pacing timer allocation:** Core 1 video uses DMA CH0–CH1 in polled mode (`INTE0 = 0`), leaving CH2–CH15 and `DMA_TIMER0..3` free. Allocate CH2/CH3 (chained ping-pong) + `DMA_TIMER0` and wire `DMA_IRQ_0` in `abi_dispatch.S`.
2. **USB DPRAM layout (`0x5010_0000`–`0x5010_0FFF`):** Reserve `1 KB` for the `2 × 256`-halfword ping-pong DMA buffers plus `1–2 KB` for the 8-bit streaming ring buffer (zero Main SRAM cost).
3. **Unified refill ISR:** One-shot (`PCM_PLAY`) and streaming (`PCM_START`/`WRITE`) share the same 256-sample refill ISR (branching on mode: linear pointer + remaining count vs. 8-bit ring-buffer head/tail), which is also a natural place for optional click-free software volume scaling or 2× linear interpolation.

---

## 5. Hardware Note: Wiring `GP22` PWM to a 3.5 mm (1/8") Mono Audio Jack

To replace (or supplement) the piezo with a standard **3.5 mm TRS line-out jack** for powered desktop speakers—using the exact same `GP22` (`PWM3 A`) pin and zero software changes—connect a 4-part passive voltage divider, RC low-pass filter, and DC-blocking capacitor:

### Schematic

```text
                                            C2 (1 uF, DC block)
  Pico Pin 29 / GP22 ---[ R1: 2.2 kOhm ]---+-------||-------+---> TRS Tip (Left)
                                           |                |
                                     +-----+-----+          +---> TRS Ring (Right)
                                     |           |          |
                                 [R2: 1 kOhm] [C1: 22 nF] [R3: 100 kOhm]*
                                     |           |          |
                                     +-----+-----+----------+
                                           |
                                          GND ------------------> TRS Sleeve (GND)

  * R3 (100 kOhm) is optional; it bleeds C2 to 0 V when unplugged to reduce plug-in pop.
```

### Netlist

| Node | Connected Pins |
| :--- | :--- |
| **`PWM_IN`** | Pico Pin 29 (`GP22` / `PWM3 A`) — `R1` pin 1 |
| **`FILT`** | `R1` pin 2 — `R2` pin 1 — `C1` pin 1 — `C2` (`+` if polarized) |
| **`LINE_OUT`** | `C2` (`-` if polarized) — `R3` pin 1 *(optional)* — TRS **Tip** (Left) — TRS **Ring** (Right) |
| **`GND`** | Pico `GND` — `R2` pin 2 — `C1` pin 2 — `R3` pin 2 *(optional)* — TRS **Sleeve** |

### Component Values & Derivation
- **Level scaling (`R1 = 2.2 kΩ`, `R2 = 1 kΩ`):** Scales `3.3 Vpp` down to `3.3 × (1 / 3.2) ≈ 1.03 Vpp` (standard consumer line level).
- **PWM carrier low-pass filter (`R_th = R1 || R2 ≈ 688 Ω`, `C1 = 22 nF`):** Cutoff `f_c = 1 / (2π · 688 · 22 nF) ≈ 10.5 kHz` (use `15 nF` for `~15.4 kHz` if extra treble is desired). Strips the `123 kHz` / `492 kHz` PWM carrier cleanly.
- **DC-blocking capacitor (`C2 = 1 µF`–`10 µF`):** Removes the `~0.5 V` resting DC bias so the output swings symmetrically `±0.5 V` around `0 V`. Into a `10 kΩ` powered-speaker input, `1 µF` passes bass down to `~16 Hz`.
- **Mono-to-stereo mirroring:** Tying TRS **Tip** and **Ring** together drives both stereo speaker inputs identically from the single mono output.
- **Powered speakers vs. passive headphones:** This passive circuit is designed for high-impedance (`>= 10 kΩ`) powered speakers or line-in. To drive low-impedance (`16–32 Ω`) passive headphones directly, add a small headphone amp breakout (e.g., `MAX97220` or `TPA6130A2`) after `LINE_OUT`.

---

## 6. Results of Prototype Experiment

A throwaway blocking PWM-DAC test (`BIOS_AUDIO_PCM_TEST` + `disks/audio_test/`) was run on real Oasis32 hardware with the stock **Adafruit #160 bare passive piezo** wired directly to `GP22` (`PWM3 A`):

### Host Quality Observation (Bit Depth vs. Sample Rate)
- A ~2.9 s spoken-word clip exported as **22,050 Hz unsigned 8-bit WAV** (`taskcrisis.wav`, 63,738 B) had an unacceptable quantization noise floor (~50 dB theoretical SNR) even on a clean desktop audio interface (Focusrite).
- The same clip exported as **11,025 Hz signed 16-bit WAV** (`task16.wav`, 63,738 B — identical file size) sounded clean and natural. For speech, bit depth mattered far more than sample rate.
- At `f_sys = 126 MHz`, raw 16-bit PWM is unusable (`1.92 kHz` audible carrier), but shifting signed 16-bit samples to **10-bit** (`123.0 kHz`, ~62 dB), **11-bit** (`61.5 kHz`, ~68 dB), or **12-bit** (`30.8 kHz`, ~74 dB) keeps the carrier ultrasonic while substantially lowering the noise floor.

### On-Hardware Piezo Findings
- **Original speech (`taskcrisis.wav` 8-bit @ 22,050 Hz; `task16.wav` 10/11/12-bit @ 11,025 Hz, 37% peak):** Barely audible even with an ear directly against the piezo; only a faint end-of-playback DC step click was clearly heard.
- **4× digitally boosted/clamped speech (`task16.wav` @ 11-bit PWM):** Confirmably playing the speech with an ear next to the piezo, but still far too quiet to be usable.
- **Full-scale ~2 kHz sine wave (22,050 Hz, 11-bit PWM):** Plenty loud (even slightly too loud), confirming the PWM-DAC hardware/software produces full 3.3 Vpp output cleanly.
- **Reference `BIOS_AUDIO_TONE(2000)` square wave:** Slightly louder than the 2 kHz sine (~2 dB, matching the `4/π` fundamental ratio of a square wave vs. sine wave).
- **Triangle frequency sweep (`250 Hz` → `5 kHz`, 50% amp, 11-bit PWM):** All steps were audible, getting progressively louder with frequency. Most comfortable loudness was at **1.0–1.5 kHz**; everything **below 800 Hz** was quite quiet.
- **Software volume ladder (`100%` → `3%` @ 2 kHz sine, 11-bit PWM):** Worked cleanly — **100%** was too loud, **50% and 25%** were comfortable, and **12% and below** were quite faint.
- **3-voice chiptune tests (both initial 12.5%/voice and retuned 25–31%/voice in the 1.0–2.1 kHz sweet spot):** Even when retuned into the piezo's resonant band, the bare piezo produced only clangy chimes with no discernible harmony or snare percussion.

### Conclusions
1. **Bare piezo is for simple beeps only:** The 12 mm piezo rolls off steeply below ~800 Hz and distorts complex waveforms near resonance into clangy chimes. Neither speech nor polyphonic chiptunes are worthwhile on the bare piezo alone.
2. **PWM-DAC works cleanly and is straightforward to drive:** Full-scale 11-bit PWM (`61.5 kHz` carrier) produced clean, loud sine output and smooth software volume scaling. Wiring up the 4-part passive RC filter + 3.5 mm TRS line-out jack (Section 5) or a small amp/speaker will unlock proper digital audio in a future hardware revision.
3. **Future PCM format note:** When targeting a real speaker/line-out, prefer **10–12-bit PWM** fed from signed 16-bit (or packed 12-bit) samples over 8-bit PCM for an acceptable noise floor.
