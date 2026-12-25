# `golfpaint` — 1bpp Sprite-vs-Framebuffer Collision & 2D Ball Physics Reference

`disks/golfpaint` is an interactive 1bpp 2D golf course editor and physics game for Oasis32 DOS (`golfpaint.oasis32-exe`), loading and saving `.gfp` course files (`docs/helpfiles/gfp-format.txt`).

This document describes the **implemented** collision primitive, physics solver, and DOS game architecture in enough detail to reimplement cleanly by hand (e.g., in Itty).

---

## 1. Architecture & File Map

The implementation separates pure collision/physics/codec logic from video/input/audio/filesystem glue:

| File | Responsibility | Dependencies |
| :--- | :--- | :--- |
| `sprite_fb_repulsion.S` | `16×16` sprite mask vs. arbitrary 1bpp framebuffer overlap & aggregate repulsion vector | Pure RV32IMAC (zero `.data`/`.bss`, PIC-safe) |
| `ball_physics.h` / `ball_physics.S` | Substepped 2D ball physics (`ball_init`, `ball_hit`, `ball_depenetrate`, `ball_step_frame`) | `sprite_fb_repulsion`, `draw_isqrt` |
| `gfp_format.h` / `gfp_format.S` | `.gfp` v1 40-byte header encode/decode/validation (`docs/helpfiles/gfp-format.txt`) | Pure RV32IMAC leaf functions |
| `golfpaint.S` | DOS CLI `<file.gfp>` loader/saver, `PLAY`/`EDIT`/`TEST` modes, backing store, Sprites 0–3, HUDs, piezo audio | Public BIOS/DOS ABI, `oasis32_oafs`, `oasis32_path`, `oasis32_draw`, `oasis32_strings` |
| `*_test.S` (`sprite_fb_repulsion`, `ball_physics`, `gfp_format`) | Tier 1 RAM unit tests | Linked into `disks/test_suite` |

### Why a Backing-Store Framebuffer Is Required
All terrain drawing (Paint/Erase) modifies a `38,400`-byte `.bss` backing store (`backing_fb`), never live `VIDEO_FRAMEBUF_BASE`. `ball_physics` queries `backing_fb`, which is blitted to `VIDEO_FRAMEBUF_BASE` after `BIOS_VIDEO_WAIT_VSYNC` before drawing any transient overlays (the solid XOR aim line in `PLAY`/`TEST` or the dotted XOR Left-Shift straight-line guide in `EDIT`). Transient overlays therefore never interfere with collision sensing.

---

## 2. Collision Primitive: `sprite_fb_repulsion`

### Mathematical Definition & Even-Sized Centering
Given a `16×16` LSB-left opacity mask (`bit 0` = leftmost pixel) placed at signed top-left `(sx, sy)` over a 1bpp row-major, LSB-left framebuffer of size `(fb_width, fb_height)` (where `fb_width` is a positive multiple of 8):

For every overlapping pixel `(px, py)` in sprite-local coordinates (`0..15`), sum the vector pointing from the colliding pixel toward the exact geometric center `(7.5, 7.5)`:

$$N = |\text{overlap}| \in [0, 256]$$
$$r_x = \sum (15 - 2 \cdot px) = 15 \cdot N - 2 \sum px \in [-1024, +1024]$$
$$r_y = \sum (15 - 2 \cdot py) = 15 \cdot N - 2 \sum py \in [-1024, +1024]$$

Key invariants:
- **Exact symmetry:** Doubling `(7.5 - px)` to `(15 - 2*px)` keeps all math exact integers with zero half-pixel bias. Symmetric pairs `(px, 15 - px)` cancel to exact `0`, so a symmetric ball resting on a flat horizontal floor always yields `rx == 0` and never drifts sideways.
- **No overflow:** Maximum magnitude is `1024` (when exactly half of a solid `16×16` sprite overlaps: $16 \times (15 + 13 + \dots + 1) = 1024$).
- **Out-of-bounds = solid (`1`):** Any pixel outside `[0, fb_width) × [0, fb_height)` is treated as colliding (`1`), so screen edges automatically act as solid walls.
- **Surrounded / symmetric pinch:** `N > 0` with `rx == 0 && ry == 0` is distinguishable from a miss (`N == 0`).

### Assembly Interface & Algorithm
```text
sprite_fb_repulsion(a0=sprite_mask, a1=fb, a2=fb_width, a3=fb_height, a4=sx, a5=sy)
  -> a0=count (0..256), a1=rx (-1024..1024), a2=ry (-1024..1024)
```
1. Precompute `stride = fb_width >> 3`, `byte_x = sx >> 3` (arithmetic right shift for negative `sx`), and `bit_off = sx & 7`.
2. For each row `py = 0..15`:
   - Load `mask_row = sprite_mask[py]`; skip if `0`.
   - If `y = sy + py` is vertically OOB (`(uint32_t)y >= fb_height`), `overlap = mask_row`.
   - Otherwise load 3 consecutive bytes `b0, b1, b2` at `fb + y*stride + byte_x + (0..2)` (substituting `0xFF` for any column `< 0` or `>= stride`), form `fb_bits = b0 | (b1 << 8) | (b2 << 16)`, and compute `overlap = mask_row & (fb_bits >> bit_off)`. Skip if `0`.
   - Accumulate row popcount `k` and `row_sum_px` across the 4 nibbles of `overlap` using a 16-byte PC-relative LUT (`LUT[n] = (pop[n] << 4) | sum_pos[n]`), then add `k * py` to `sum_py`.
3. After the loop: if `N == 0`, return `(0, 0, 0)`; else compute `15*N - 2*sum_px` and `15*N - 2*sum_py`.

### Planned Itty Binding (`video.imod`)
When porting to Itty, wrap `sprite_fb_repulsion` as a native primitive (e.g., `sprite_fb_repulsion(pat, x, y, out_map) -> bool`) reading `VIDEO_SPRITE_PAT_BASE + pat * 64 + 32` against the world/backing buffer, writing `count`, `rx`, `ry` into `out_map` after the GC-free kernel finishes. All higher-level physics below can then be written directly in Itty.

---

## 3. Three-Mask Sensor Architecture

All circular brushes/masks are **even-sized** (`2×2` through `16×16`) centered at `(7.5, 7.5)` with exact 4-way symmetry, and use a consistent hotspot `sx = cx - 8`, `sy = cy - 8`.

The ball physics uses three concentric masks (all configurable in `ball_physics.h`):

| Role | Default Mask | Halo Beyond Ball | Purpose |
| :--- | :--- | :--- | :--- |
| **`BALL_MASK`** | `Brush 4` (`10×10`) | `0 px` | Hard contact detection and Bresenham depenetration. |
| **`GROUND_MASK`** | `Brush 5` (`12×12`) | `1 px` | Exact touching / grounded predicate and wake-on-erase trigger. |
| **`FEELER_MASK`** | `Brush 7` (`16×16`) | `3 px` | Smoothed surface normal estimation across stair-stepped slopes and V-valleys. |

### Two Critical Sensor Invariants
1. **Separate `GROUND_MASK` from `FEELER_MASK` to prevent hovering:** A 3 px feeler (`Brush 7`) averages stair-stepped risers into clean slope normals and centers V-valleys cleanly, *but* it hits 1–3 px before the ball touches the floor. Using the 1 px `GROUND_MASK` (`Brush 5`) for the grounded predicate eliminates hover while still using `FEELER_MASK` for the normal direction (falling back to `GROUND_MASK` or the penetration vector if `FEELER_MASK` cancels to `(0, 0)`).
2. **`GROUND_MASK` must respect `V_BOUNCE_MIN`:** Because `GROUND_MASK` touches 1 px *before* `BALL_MASK`, a fast-falling ball hits `GROUND_MASK` one substep prior to impact. If the grounded handler unconditionally canceled inward `v_n`, the ball would brake to `v_n = 0` on its 1 px halo cushion and never bounce. Therefore, the grounded handler **only** cancels inward `v_n` (and marks `grounded = 1`) when `-v_n <= V_BOUNCE_MIN`; faster impacts pass through un-damped so `BALL_MASK` triggers the real bounce on the next substep.

---

## 4. Fixed-Point Units, Substepping & Tuned Parameters

### Fixed-Point Pairing
| Quantity | Format | Scale | Why This Scale |
| :--- | :--- | :--- | :--- |
| Substeps per 60 Hz frame | `N_SUB = 8` | 480 Hz tick | Keeps max displacement `<= 2 px/substep`, preventing tunneling through 1 px walls. |
| Velocity `(vx, vy)` | Signed Q24.8 (`px/frame`) | `256 = 1 px/frame` (`60 px/s`) | Fine gravity and slope acceleration without 64-bit math. |
| Position `(fx, fy)` (center) | Signed Q21.11 (`px`) | `2048 = 1 px` (`256 × N_SUB`) | Each substep is simply `fx += vx; fy += vy;` — **zero shift and zero low-speed truncation**. Integer center: `cx = (fx + 1024) >> 11`. |
| Unit normal `(nx, ny)` | Signed Q1.8 | `256 = 1.0` | Dot product `v_n = (vx*nx + vy*ny) >> 8` never overflows 32-bit signed math (`4096 × 256 ≈ 10⁶`). |

*(Note for Itty: if implementing in Itty using standard integers, the exact same integer scaling—position in `1/2048 px`, velocity in `1/256 px/frame`, normal in `1/256`—avoids floating point and reproduces identical behavior.)*

### Tunable Parameters (`ball_physics.h`)
| Constant | Value | Meaning |
| :--- | :--- | :--- |
| `BALL_G_SUB` | `4` | Gravity per substep (`32` Q24.8/frame = `0.125 px/frame²` ≈ `450 px/s²`). |
| `BALL_V_MAX` | `4096` | Radial speed cap (`16 px/frame` = `2 px/substep` = `960 px/s`). |
| `BALL_HIT_SCALE` | `16` | `H` hit velocity = `(cursor - ball_center) * 16` (256 px distance hits `V_MAX`). |
| `BALL_RESTITUTION_Q8` | `102` | Bounce coefficient `e = 102 / 256 ≈ 0.40`. |
| `BALL_V_BOUNCE_MIN` | `192` | Minimum inward normal speed to bounce (`0.75 px/frame`); below this, `v_n` clamps to `0`. |
| `BALL_IMPACT_TANG_Q8` | `230` | Tangential velocity retained on bounce (`230 / 256 ≈ 0.90`). |
| `BALL_ROLL_DRAG_Q8` | `248` | Per-frame rolling drag (`248 / 256 ≈ 0.969/frame`, applied **once per frame**, not per substep). |
| `BALL_V_STOP` | `48` | Fast-sleep speed threshold (`~0.19 px/frame`, `V_STOP² = 2304`). |
| `BALL_MU_S_Q8` | `64` | Static friction cone (`64 / 256 = 0.25`, `~14°` max slope for fast sleep). |
| `BALL_SLEEP_FRAMES` | `12` | Consecutive frames inside cone & `< V_STOP` to enter fast sleep (`0.2 s`). |
| `BALL_V_STILL_SQ` | `16384` | Crevice-sleep speed cap (`128²`, `0.5 px/frame`). |
| `BALL_STILL_RADIUS` | `1` | Displacement anchor box radius (`3×3` pixel box: `|dx|, |dy| <= 1`). |
| `BALL_STILL_FRAMES` | `24` | Consecutive grounded frames inside the `3×3` box to enter crevice sleep (`0.4 s`). |
| `BALL_MAX_DEPEN_STEPS` | `8` | Maximum Bresenham depenetration steps per collision. |

**Why rolling drag is applied once per frame (not per substep):** With integer division truncating toward zero (`(v * drag) / 256`), per-substep drag subtracts at least `1` unit every substep (`8` units/frame) even when `|v|` is tiny, which exceeds tangential gravity on shallow slopes (`~6.4` units/frame on a 1-in-5 slope) and causes stalling. Applying `248/256` once per frame loses at most `1` unit/frame at low speed while still smoothly coasting flat-floor motion to rest in ~2 seconds.

---

## 5. Physics Algorithm (Implementation Pseudocode)

### Ball State
```text
struct BallState:
    fx, fy          # Q21.11 center position
    vx, vy          # Q24.8 velocity
    grounded        # 0 = air, 1 = grounded
    sleeping        # 0 = awake, 1 = sleeping
    sleep_cnt       # consecutive frames meeting fast-sleep cone criteria
    last_nx, last_ny# Q1.8 last surface unit normal
    anchor_x, anchor_y # integer center pixel anchor for crevice sleep
    still_cnt       # consecutive frames inside 3x3 box around anchor
```

### Helper: Radial Clamp & Unit Normal
```text
clamp_vel(vx, vy):
    v2 = vx*vx + vy*vy
    if v2 <= V_MAX * V_MAX: return (vx, vy)
    mag = isqrt(v2)
    return (vx * V_MAX / mag, vy * V_MAX / mag)

normalize_q8(rx, ry):
    mag = isqrt(rx*rx + ry*ry)          # >= 1
    nx = round_div(rx * 256, mag)       # add/sub (mag >> 1) before signed div
    ny = round_div(ry * 256, mag)
    return (nx, ny)
```

### Initialization & Hit
```text
ball_init(state, cx, cy):
    state.fx = cx << 11;  state.fy = cy << 11
    state.vx = 0;         state.vy = 0
    state.grounded = 0;   state.sleeping = 0
    state.sleep_cnt = 0;  state.still_cnt = 0
    state.last_nx = 0;    state.last_ny = 0
    state.anchor_x = cx;  state.anchor_y = cy

ball_hit(state, target_x, target_y) -> hit_speed:
    cx = (state.fx + 1024) >> 11
    cy = (state.fy + 1024) >> 11
    (vx, vy) = clamp_vel((target_x - cx) * HIT_SCALE,
                         (target_y - cy) * HIT_SCALE)
    state.vx = vx;  state.vy = vy
    state.sleeping = 0;  state.sleep_cnt = 0;  state.still_cnt = 0
    return isqrt(vx*vx + vy*vy)
```

### Bresenham Depenetration (`ball_depenetrate`)
Walks `(sx, sy)` along the **fixed** initial push ray `(rx, ry)` (fixed ray prevents 2-cycle oscillation in tight corners) until `BALL_MASK` clears or `MAX_DEPEN_STEPS` is reached:

```text
ball_depenetrate(ball_mask, fb, w, h, sx, sy, rx, ry) -> (sx, sy, cleared):
    if rx == 0 and ry == 0:
        return (sx, sy, false)
    dx = abs(rx);  step_x = (rx >= 0) ? 1 : -1
    dy = abs(ry);  step_y = (ry >= 0) ? 1 : -1
    err = dx - dy
    for step in 1 .. MAX_DEPEN_STEPS:
        e2 = 2 * err
        if e2 > -dy: err -= dy;  sx += step_x
        if e2 <  dx: err += dx;  sy += step_y
        (count, _, _) = sprite_fb_repulsion(ball_mask, fb, w, h, sx, sy)
        if count == 0:
            return (sx, sy, true)
    return (sx, sy, false)
```

When `cleared == true`, update `(fx, fy)` by the **integer displacement** rather than snapping to the grid:
```text
fx += (new_sx - old_sx) << 11
fy += (new_sy - old_sy) << 11
```
This preserves sub-pixel fractions on untouched axes (e.g., a pure vertical floor push `Δsx = 0, Δsy = -1` leaves `fx` intact so slow horizontal rolling never stalls). If `cleared == false` (surrounded or user drew directly onto the ball), revert `(fx, fy)` to the substep's prior clear position and zero `(vx, vy)`.

### Per-Frame Step (`ball_step_frame`)
```text
ball_step_frame(state, masks, fb, w, h) -> max_bounce_impact:
    max_impact = 0
    (sx, sy) = sprite_pos(state.fx, state.fy)    # ((f + 1024) >> 11) - 8

    # 1. Wake-on-erase check when sleeping
    if state.sleeping:
        (gcnt, _, _) = sprite_fb_repulsion(masks.ground, fb, w, h, sx, sy)
        if gcnt != 0:
            return 0                             # still supported -> stay asleep
        state.sleeping = 0; state.sleep_cnt = 0; state.still_cnt = 0; state.grounded = 0

    # 2. Substep loop (N_SUB = 8)
    grounded = 0
    for sub in 1 .. N_SUB:
        prev_fx = state.fx;  prev_fy = state.fy

        # Gravity + radial speed cap + exact position integration
        (state.vx, state.vy) = clamp_vel(state.vx, state.vy + G_SUB)
        state.fx += state.vx
        state.fy += state.vy
        (sx, sy) = sprite_pos(state.fx, state.fy)

        # 2a. Hard contact (BALL_MASK)
        (cnt, rx, ry) = sprite_fb_repulsion(masks.ball, fb, w, h, sx, sy)
        if cnt > 0:
            old_sx = sx;  old_sy = sy
            (new_sx, new_sy, cleared) = ball_depenetrate(masks.ball, fb, w, h, sx, sy, rx, ry)
            if not cleared:
                state.fx = prev_fx;  state.fy = prev_fy
                state.vx = 0;        state.vy = 0
                (sx, sy) = sprite_pos(state.fx, state.fy)
            else:
                state.fx += (new_sx - old_sx) << 11
                state.fy += (new_sy - old_sy) << 11
                sx = new_sx;  sy = new_sy

                # Smoothed surface normal via FEELER_MASK (fallback: penetration ray)
                (fcnt, frx, fry) = sprite_fb_repulsion(masks.feeler, fb, w, h, sx, sy)
                (nrx, nry) = (fcnt > 0 and (frx|fry) != 0) ? (frx, fry) : (rx, ry)
                (nx, ny) = normalize_q8(nrx, nry)
                state.last_nx = nx;  state.last_ny = ny

                # Bounce or cancel inward normal velocity
                v_n = (state.vx * nx + state.vy * ny) >> 8
                if v_n < 0:
                    vnx = (v_n * nx) >> 8;  vny = (v_n * ny) >> 8
                    vtx = state.vx - vnx;   vty = state.vy - vny
                    if -v_n > V_BOUNCE_MIN:
                        if -v_n > max_impact: max_impact = -v_n
                        v_n_ref = (-v_n * RESTITUTION_Q8) >> 8
                        vtx = trunc_div(vtx * IMPACT_TANG_Q8, 256)
                        vty = trunc_div(vty * IMPACT_TANG_Q8, 256)
                        state.vx = vtx + ((v_n_ref * nx) >> 8)
                        state.vy = vty + ((v_n_ref * ny) >> 8)
                    else:
                        state.vx = vtx
                        state.vy = vty

        # 2b. Grounded & slope-rolling check (GROUND_MASK + FEELER_MASK)
        (gcnt, grx, gry) = sprite_fb_repulsion(masks.ground, fb, w, h, sx, sy)
        if gcnt == 0:
            grounded = 0
        else:
            grounded = 1
            (fcnt, frx, fry) = sprite_fb_repulsion(masks.feeler, fb, w, h, sx, sy)
            (nrx, nry) = (fcnt > 0 and (frx|fry) != 0) ? (frx, fry) : (grx, gry)
            if (nrx | nry) != 0:
                (nx, ny) = normalize_q8(nrx, nry)
                state.last_nx = nx;  state.last_ny = ny
                v_n = (state.vx * nx + state.vy * ny) >> 8
                if v_n < 0:
                    if -v_n > V_BOUNCE_MIN:
                        # Fast approach: do not cancel v_n; let BALL_MASK bounce next substep
                        grounded = 0
                    else:
                        state.vx -= (v_n * nx) >> 8
                        state.vy -= (v_n * ny) >> 8

    # 3. Per-frame rolling drag & dual sleep hysteresis
    state.grounded = grounded
    if grounded:
        state.vx = trunc_div(state.vx * ROLL_DRAG_Q8, 256)
        state.vy = trunc_div(state.vy * ROLL_DRAG_Q8, 256)
    v2 = state.vx * state.vx + state.vy * state.vy

    # 3a. Fast flat-floor / gentle-slope sleep (12 frames = 0.2 s)
    if grounded and v2 < V_STOP^2 and state.last_ny < 0 and abs(state.last_nx) * 256 < MU_S_Q8 * (-state.last_ny):
        state.sleep_cnt += 1
        if state.sleep_cnt >= SLEEP_FRAMES:
            state.vx = 0; state.vy = 0; state.sleeping = 1
            return max_impact
    else:
        state.sleep_cnt = 0

    # 3b. Displacement-windowed crevice sleep (24 frames = 0.4 s in 3x3 box;
    #     tolerates 1-px micro-hop `grounded==0` flickers, sleeps on grounded frame)
    cx = (state.fx + 1024) >> 11
    cy = (state.fy + 1024) >> 11
    if v2 < V_STILL_SQ and abs(cx - state.anchor_x) <= 1 and abs(cy - state.anchor_y) <= 1:
        state.still_cnt += 1
        if state.still_cnt >= STILL_FRAMES and grounded:
            state.vx = 0; state.vy = 0; state.sleeping = 1
    else:
        state.anchor_x = cx;  state.anchor_y = cy;  state.still_cnt = 0

    return max_impact
```

### Why Dual Sleep Works Without False-Sleeping on Ramps
- **Fast sleep (`3a`):** On flat floors and gentle slopes (`<= 14°`), `sleep_cnt` settles the ball cleanly in `0.2 s`.
- **Crevice sleep (`3b`):** In narrow, slightly asymmetric V-crevices, the net feeler normal can tilt beyond `14°` (failing `3a`), or the ball can micro-oscillate across a 1–2 px boundary. Tracking a `3×3` pixel anchor box over `24` frames (`0.4 s`) catches both cases cleanly while still never false-sleeping at a ramp apex: even on a gentle `15°` ramp, tangential gravity ($0.125 \sin 15^\circ \approx 0.0325\text{ px/frame}^2$) accelerates the ball out of the `3×3` box ($> 1.5\text{ px}$) in ~10 frames (and ~6 frames on a `45°` ramp), well under `24` frames.

---

## 6. Non-Blocking Piezo Audio & Victory Sequencer

`golfpaint.S` drives the piezo buzzer via `BIOS_AUDIO_TONE` + wrap-safe 32-bit microsecond polling via `BIOS_TIME_US`:

- **Configurable parameters (`golfpaint.S`):**
  - `BIP_DURATION_MS = 20` (bip length in ms; polled around 60 Hz VSYNC)
  - `BIP_HIT_FREQ_MIN / MAX = 300 .. 1100` Hz (mapped linearly over `hit_speed ∈ [0, BALL_V_MAX]`)
  - `BIP_BOUNCE_FREQ_MIN / MAX = 220 .. 880` Hz (mapped linearly over `impact ∈ [BALL_V_BOUNCE_MIN, BALL_V_MAX]`)
- **State machine:** `bip_start(freq)` plays a single bip; `tune_start(note_tbl)` steps through `{ uint16_t freq_hz, uint16_t dur_ms }[]` (used for the `C5-E5-G5-C6` victory arpeggio on Pin contact); `bip_poll()` advances or silences when `(uint32_t)(now_us - bip_start_us) >= bip_dur_us`; `bip_stop()` silences immediately on `F1` help, SD save, mode switch, or DOS exit.
- **Post-tune `Best` save:** On a new `Best` in `PLAY` mode (when `file_exists && !dirty`), the victory tune plays immediately and the `.gfp` disk rewrite is deferred until the tune finishes (flashing `" SAVING "` centered on screen during the SD write, and also flushing on early `R`/`M`/`ESC`).

---

## 7. DOS CLI, Modes, Controls & Unit Tests

### Command-Line Usage & Persistence
- `golfpaint <file.gfp>` (requires `.gfp` extension and valid parent directory on OasisFS).
- Existing `.gfp` files load and start in **`PLAY`** mode; non-existent paths initialize a blank 2-px-bordered canvas and start in **`EDIT`** mode (created on first save).
- **`S`** saves the full 38,440 B `.gfp` from any mode (displaying `" SAVING "` centered during SD I/O and a 1.5 s `"Saved"` confirmation).

### Three Modes (Cycled with `M`)
- **`PLAY`:** Crosshair cursor (Sprite 0), ball (Sprite 1), Tee sign (Sprite 2), Pin flag (Sprite 3). If Tee or Pin is undefined, displays an error until you press `M` or `ESC`. Otherwise spawns the ball 18 px above `tee_y`; while sleeping, draws a solid XOR aim line (`DRAW_GLYPH_WHITE` + `DRAW_BLEND_XOR`) from ball to crosshair and left-click hits (`+1` Stroke). Minimal row-58 HUD: `Par: X  Strokes: Y  Best: Z` (`?` when 0). Contacting the Pin (`|bx - pin_x| <= 8`, `pin_y - 16 <= by <= pin_y + 4`) plays the victory tune, updates `Best` (persisting to disk after the tune iff `file_exists && !dirty`), and shows `` `r` to restart ``. `R` restarts anytime; `ESC` quits immediately to DOS.
- **`EDIT`:** Brush cursor (Sprite 0); **left-click/drag paints**, **right-click/drag erases**; `LShift` previews a dotted guide line (`DRAW_GLYPH_DITHER25`) and `LShift` + click draws/erases a straight line from the last stroke point; scroll wheel resizes brush (`2×2..16×16`). `T` places Tee, `P` places Pin, `+`/`-` adjust `Par`, `Backspace` clears to 2 px border. Any edit other than `Par` clears `Best` to `0` and marks dirty (`Par` marks dirty without clearing `Best`). `ESC` prompts `Unsaved changes! Save? (y/n, Esc=cancel)` when dirty.
- **`TEST`:** Same crosshair/aim-line/left-click hit physics and `R` restart as `PLAY`, plus `D` to drop ball at cursor; does not track `Strokes` or update `Best`.

### Build Targets & Verification
- **DOS executable:** `golfpaint-oasis32-exe` (`build/disks/golfpaint/golfpaint.oasis32-exe`)
- **Tier 1 unit tests (`test_suite-oasis32-boot`):**
  - `sprite_fb_repulsion_test.S`: empty buffer/mask, 4 corners × all 8 `bit_off` alignments, horizontal floor, left/right walls, 45° diagonal, all 4 OOB edges + max `±1024`, fully OOB/submerged symmetric sprites, ABI & canary checks.
  - `ball_physics_test.S`: `ball_init`, `ball_hit` + radial clamp, `ball_depenetrate` (floor + zero vector), free-fall bounce & sleep on flat floor, wake-on-erase, anti-tunneling at `V_MAX` against a 1 px wall, 45° ramp rolling without false sleep, asymmetric V-crevice settling, ABI & canary checks.
  - `gfp_format_test.S`: `gfp_meta_init`, `.gfp` v1 header encode/decode round-trips (default, populated, odd widths, partial negative coords), and rejection of NULL/size/magic/version/dims/overflow/OOB-coord errors.
