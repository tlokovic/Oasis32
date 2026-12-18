# `golfpaint` — Sprite-vs-Framebuffer Repulsion Primitive & 2D Ball Physics Sandbox

## 1. Motivation & Approach

### Problem Statement
A 2D ball-physics game on Oasis32 (eventually written in Itty) needs a fast, reusable collision primitive for a `16×16` sprite ball interacting with arbitrary geometry drawn directly into a 1bpp row-major, LSB-left framebuffer (either Oasis32's live `640×480` `FRAMEBUF` or an off-screen backing/world buffer with the same pixel layout).

A single primitive can serve all three physics queries:
1. **Collision detection** — Does the sprite's `16×16` opacity mask overlap any lit (`1`) pixels in the framebuffer?
2. **Collision restitution (depenetration)** — Rather than backtracking along the ball's velocity vector (which behaves poorly on slopes and corners), walk the ball via Bresenham stepping along the *aggregate push direction* of all overlapping pixels until clear.
3. **Non-penetrating surface normal / slope sensing** — Run the exact same query with a slightly inflated "feeler" mask centered on the ball (e.g., a `14×14` or `16×16` feeler around a `12×12` ball). Even when the ball itself is not penetrating or moving, the feeler samples nearby stair-stepped pixels to estimate the local surface normal and nudge the ball down a slope.

### Aggregate Repulsion Vector & Even-Sized Centering
For every overlapping pixel `(px, py)` in sprite-local coordinates (`0..15`), contribute a vector pointing from the colliding pixel toward the sprite center `(cx, cy)`:

$$\vec{r} = \sum_{(px, py) \in \text{overlap}} (cx - px,\; cy - py)$$

- **Why `15 - 2*px` (even-sized `16×16`):** The exact geometric center of `0..15` is `(7.5, 7.5)`. Using integer `(7, 7)` introduces a 1-unit asymmetry per pixel (`7 - 0 = +7` vs. `7 - 15 = -8`), which would cause a ball resting on a flat horizontal floor to drift sideways. Scaling by `2` keeps all math exact integers:

  $$r_x = \sum (15 - 2 \cdot px) = 15 \cdot N - 2 \sum px$$
  $$r_y = \sum (15 - 2 \cdot py) = 15 \cdot N - 2 \sum py$$

  where $N$ is the total count of overlapping pixels (`0..256`).
  - Symmetric pairs `(px, 15 - px)` cancel to exact `0` (`+15 + (-15) = 0`).
  - Doubling both components leaves vector direction and quadrant unchanged for Bresenham walking and fixed-point normal calculations.
  - Bounds: $0 \le N \le 256$, and $|r_x|, |r_y| \le 1024$ (achieved when exactly half the `16×16` sprite overlaps: $16 \times (15+13+\dots+1) = 1024$). No 16-bit or 32-bit overflow is possible.

### Boundary & Degenerate-Case Semantics
- **Out-of-bounds = colliding (`1`):** Any pixel outside `[0, fb_width) × [0, fb_height)` is treated as solid (`1`). A sprite partially crossing a screen edge is automatically pushed back into bounds.
- **One-sided pinch (valley):** Symmetric left/right contacts cancel in `rx` while summing upward in `ry`, yielding a clean escape vector.
- **Surrounded / symmetric pinch (`count > 0`, `rx == 0`, `ry == 0`):** Callers distinguish this from a miss (`count == 0`). With timestep clamping keeping penetration under half the ball's diameter this should be rare; when it occurs, the depenetration loop should stop cleanly ("stay put") rather than diverging or looping infinitely.

### Why Arbitrary Buffers Matter
Even this interactive test demo needs a separate backing-store framebuffer so the transient restitution-vector overlay drawn onto live `FRAMEBUF` does not collide with the probe on the next frame. Keeping the assembly kernel parameterized by `(fb, fb_width, fb_height)` makes it immediately reusable for off-screen world buffers, double-buffered demos, and small synthetic unit-test buffers.

---

## 2. Proposed Assembly Interface

Pure RV32IMAC function with zero BIOS/DOS/Itty dependencies, zero `.data`/`.bss`, PIC-safe (PC-relative `.rodata` only), and alignment-safe (byte loads only for `fb`, halfword loads for `sprite_mask`).

```text
sprite_fb_repulsion
  Inputs (RISC-V ILP32):
    a0 = sprite_mask   const uint16_t* (2-byte aligned, 16 rows x uint16_t = 32 B,
                                        LSB-left opacity mask; bit 0 = leftmost px)
    a1 = fb            const uint8_t*  (1bpp row-major framebuffer, LSB-left)
    a2 = fb_width      int32_t         (width in pixels; MUST be a multiple of 8, > 0)
    a3 = fb_height     int32_t         (height in pixels; > 0)
    a4 = sx            int32_t         (signed top-left X of sprite relative to fb)
    a5 = sy            int32_t         (signed top-left Y of sprite relative to fb)

  Outputs:
    a0 = count         uint32_t        (number of overlapping pixels, 0..256)
    a1 = rx            int32_t         (15 * count - 2 * sum_px; 0 if count == 0)
    a2 = ry            int32_t         (15 * count - 2 * sum_py; 0 if count == 0)
```

*(Note: Returning `(a0, a1, a2)` is a compact assembly convention; if a C-ABI-compatible wrapper is ever needed, a 3-instruction adapter can store `rx`/`ry` through out-pointers.)*

### Future Itty Binding (Deferred Until After Demo Validation)
Once validated in assembly, `itty`'s `video.imod` can wrap this kernel directly as:
- `sprite_fb_repulsion(pat, x, y, out_map) -> bool`
  - Reads opacity plane `VIDEO_SPRITE_PAT_BASE + pat * 64 + 32` against `VIDEO_FRAMEBUF_BASE` (`640×480`).
  - Runs the GC-free assembly kernel **first**, then writes `out_map["count"]`, `out_map["rx"]`, `out_map["ry"]` (zeroed on miss) and returns `count != 0`.
  - Can later be extended with an off-screen buffer variant without changing the kernel.

---

## 3. Proposed Algorithm

Oasis32 framebuffers and sprite masks are **LSB-left** (`bit 0` = leftmost pixel) and **little-endian** (`docs/helpfiles/video.txt`).

### Setup (Once Per Call)
1. `stride = fb_width >> 3` (bytes per scanline).
2. `byte_x = sx >> 3` (arithmetic right shift `srai`, handles negative `sx` cleanly).
3. `bit_off = sx & 7` (`0..7`).
4. Initialize accumulators: `total_count = 0`, `sum_px = 0`, `sum_py = 0`.

### Per-Row Loop (`py = 0 .. 15`)
1. Load `mask_row = sprite_mask[py]` (`lhu`). If `mask_row == 0`, skip row.
2. Compute `y = sy + py`.
   - **Vertical OOB (`y < 0` or `y >= fb_height`):** `fb_row = 0xFFFF`, so `overlap = mask_row`.
   - **Vertical in-bounds:** Row pointer is `row_ptr = fb + y * stride`.
     For `bit_off ∈ 0..7`, 16 consecutive pixels span at most **3 bytes** (`7 + 16 = 23 <= 24` bits):
     ```text
       byte_x+0           byte_x+1           byte_x+2
       [7 6 5 4 3 2 1 0]  [7 6 5 4 3 2 1 0]  [7 6 5 4 3 2 1 0]
              └─────────────── 16 pixels ───────────────┘
              ^ bit_off
     ```
     Because `fb_width` is an exact multiple of 8, both left (`col < 0`) and right (`col >= stride`) edges fall on exact byte boundaries:
     - Load `b0`, `b1`, `b2` from `row_ptr[byte_x + 0..2]` via `lbu`, substituting `0xFF` for any column `< 0` or `>= stride`. (No horizontal bit-clipping mask is needed!)
     - `fb_bits = b0 | (b1 << 8) | (b2 << 16)`
     - `fb_row = (fb_bits >> bit_off) & 0xFFFF`
     - `overlap = mask_row & fb_row`
3. **Fast skip:** `beqz overlap, next_row`. (On non-colliding rows/frames, the loop does only the loads, shift, mask, and branch—~15 insns/row, ~2 µs at 126 MHz.)
4. **Accumulate `(k, row_sum_px)` via 16-byte PC-relative nibble LUT:**
   - Each 4-bit nibble `n ∈ 0..15` has `pop[n] ∈ 0..4` and `sum_pos[n] ∈ 0..6`.
   - Pack both into one byte: `LUT[n] = (pop[n] << 4) | sum_pos[n]` (**16 bytes total** in `.rodata`).
   - Split `overlap` into 4 nibbles `n0..n3` (at bit offsets `0, 4, 8, 12`):
     - `k = pop0 + pop1 + pop2 + pop3`
     - `row_sum_px = sum0 + (sum1 + 4*pop1) + (sum2 + 8*pop2) + (sum3 + 12*pop3)`
   - Update totals:
     - `total_count += k`
     - `sum_px += row_sum_px`
     - `sum_py += k * py` (single-cycle `mul` on RV32IMAC)

### Finalize (Once After the Loop)
```text
if total_count == 0:
    return (0, 0, 0)
rx = (total_count << 4) - total_count - (sum_px << 1)   // 15*N - 2*sum_px
ry = (total_count << 4) - total_count - (sum_py << 1)   // 15*N - 2*sum_py
return (total_count, rx, ry)
```

### Unit Test Plan (Before or Alongside the Demo)
Test `sprite_fb_repulsion` directly on small synthetic buffers (e.g., `32×32`, `stride = 4`):
- Empty buffer (in-bounds) → `(0, 0, 0)`
- Single-pixel overlap at corners `(0,0)`, `(15,0)`, `(0,15)`, `(15,15)` across all `bit_off ∈ 0..7`
- Symmetric horizontal floor → `rx == 0`, `ry < 0` (pushes up)
- Symmetric vertical wall → `ry == 0`, `rx != 0`
- 45° diagonal slope → `|rx| == |ry|`
- Left, right, top, and bottom OOB overhang (including `sx = -1`, `sx = fb_width - 15`, `sx = fb_width - 16` boundary)
- Fully submerged / fully OOB symmetric sprite → `count == sprite_area`, `rx == 0`, `ry == 0`

---

## 4. Demo Program (`disks/golfpaint`)

An interactive variant of `disks/paint_demo` (`disks/paint_demo/paint_demo.S`) for visually testing and feel-checking `sprite_fb_repulsion` on drawn shapes, corners, slopes, valleys, thin walls, and screen edges—without implementing any game physics yet.

### Key Differences from `paint_demo`
1. **Boot Image & DOS Executable Targets + Co-Located Kernel:**
   - Built as both an Oasis32 boot image (`golfpaint_boot.oasis32-boot`) and a returning DOS executable (`golfpaint.oasis32-exe`, compiled with `-DGOLFPAINT_DOS_EXE`), with `sprite_fb_repulsion.S`, `ball_physics.S`, and their Tier 1 unit tests co-located under `disks/golfpaint/` (and wired into `disks/test_suite` Tier 1).
2. **Even-Sized Circular Sprites Centered at `(7.5, 7.5)`:**
   - Replace `paint_demo`'s `(7, 7)`-centered mixed odd/even brushes with **even-sized** circular `16×16` sprites centered at `(7.5, 7.5)` (diameters `2, 4, 6, 8, 10, 12, 14, 16`; default `12×12`), so brush/probe geometry matches the `15*N - 2*sum` centering invariant.
   - Mouse cursor hotspot aligns consistently to `sx = cur_x - 8`, `sy = cur_y - 8` across sprite OAM, `stamp_brush`, and `sprite_fb_repulsion`, with the transient vector drawn from `(cur_x, cur_y)`.
3. **Backing-Store Framebuffer (`38,400` B in `.bss`):**
   - Zeroed at startup along with `.bss`; all Pencil/Eraser drawing modifies the **backing store**, never live `VIDEO_FRAMEBUF_BASE` directly.
   - `sprite_fb_repulsion` always queries the **backing store**, so the transient vector overlay never interferes with collision sensing.
4. **Per-Frame Compute, VBLANK Present & Transient Vector Overlay:**
   - On each frame:
     1. Call `sprite_fb_repulsion(active_mask, backing_fb, 640, 480, sx, sy)` and compute the normalized transient line endpoints *before* VSYNC so it does not consume VBLANK time.
     2. Pace the frame with `BIOS_VIDEO_WAIT_VSYNC`.
     3. Copy the `38,400`-byte backing store to `VIDEO_FRAMEBUF_BASE` (9,600-word `lw`/`sw` loop).
     4. If `count > 0` and `(rx != 0 || ry != 0)`, draw a **48 px normalized width-1 white line** on `VIDEO_FRAMEBUF_BASE` from `(cur_x, cur_y)` in the direction of `(rx, ry)` using `lib/draw` (`draw_isqrt` + `draw_line` with `DRAW_GLYPH_WHITE`).
     5. Display live `N`, `rx`, `ry` on the non-destructive text overlay HUD (bottom-center, redrawn only when values change) so exact symmetry (`rx == 0` on flat floors, etc.) can be verified by eye.

### Controls (Inherited from `paint_demo`)
- **Mouse move:** Moves the active circular sprite and continuously updates the restitution vector overlay.
- **Left drag:** Draw (Pencil) or erase (Eraser) into the backing store with Bresenham stroke interpolation.
- **Right click:** Toggle Pencil / Eraser.
- **Mouse wheel:** Change circular sprite/brush size (`2×2` .. `16×16`).
- **Clear / Help / Quit:** Same keyboard shortcuts as `paint_demo` (e.g., `F1` help, `Esc`/exit in DOS build).

---

## Appendix A: Target Game & Proposed Ball Physics (Phase 2 Prototype)

### Target Game Goal
**"2D golf on floating platforms"** — a single ball launched via aimed/powered hits across hand-drawn floating platforms, slopes, holes, tunnels, spires, and hazards toward a target hole.
- Players should be able to draw/edit levels and immediately playtest them on the same 1bpp bitmap (favoring hand-drawn pixel terrain over vector collision geometry).
- Limiting dynamic physics to **one ball against static terrain** avoids multi-body stacking and constraint-graph complexity, keeping the solver compact and predictable on Oasis32.

### Physics Requirements & Failure Modes to Avoid
- **Plausible bouncing & rolling:** Crisp bounces off walls, platforms, and sharp spires; smooth rolling up and down slopes with momentum and friction; plausible valley settling.
- **Guaranteed resting equilibrium:** Every shot must reliably converge to a clean rest state (no endless micro-bouncing or valley oscillation), while still distinguishing a momentary `v == 0` at a ramp apex from true rest.
- **No tunneling through thin hand-drawn lines:** Fast shots must not skip across 1–2 px platforms or walls.
- **No "toe-stubbing" on stair-stepped slopes:** Shallow pixel slopes (e.g., 1-in-5 risers) must not bounce a rolling ball backward off a 1-pixel vertical step.

### Dual-Mask Sensor Pattern
Run `sprite_fb_repulsion` with two concentric `16×16` masks centered at `(7.5, 7.5)` (e.g., a `12×12` solid ball mask and a `14×14` or `16×16` expanded feeler mask):
1. **Ball mask (hard contact):** Detects actual overlap and supplies the Bresenham depenetration direction.
2. **Feeler mask (surface normal & grounded sensor):** Detects contact/near-contact without penetration and averages over a wider arc of pixels, smoothing out stair-step risers and producing a clean upward normal (`rx ≈ 0, ry < 0`) in V-valleys.

### Chosen Physics Model: Substepped Projection + Impulse + Feeler + Sleep
*(Preferred over penalty/spring-damper—which sinks into thin lines and jitters on discrete pixel boundaries—and over full contact-manifold solvers, which are unnecessary for a single body on a 1bpp bitmap.)*

1. **Fixed-point state & substepping:**
   - Maintain ball position `(fx, fy)` and velocity `(vx, vy)` in fixed point; derive integer sprite coordinates `(sx, sy)` when querying `sprite_fb_repulsion`.
   - Substep each 60 Hz frame so displacement per substep is at most `1–2` pixels, preventing tunneling through thin hand-drawn lines and keeping any overlap under half the ball's diameter.
2. **Collision & bounce (with restitution threshold):**
   - If `ball_mask` collides:
     - Walk `(sx, sy)` along `(rx, ry)` via Bresenham until clear (with a small step cap; stop if `rx == 0 && ry == 0`), updating `(fx, fy)` accordingly.
     - Query `feeler_mask` at the cleared position for the smoothed unit normal $\hat{n}$ (falling back to the penetration normal if the feeler misses).
     - Compute inward normal velocity $v_n = \vec{v} \cdot \hat{n}$. If $v_n < 0$:
       - If $|v_n| > v_{\text{bounce\_min}}$: reflect $v_n' = -e \cdot v_n$ and apply impact friction to tangential velocity $\vec{v}_t$.
       - Else: clamp $v_n' = 0$ (kills micro-bouncing and transitions smoothly into rolling).
3. **Rolling & slope motion (when grounded):**
   - If `feeler_mask` hits, the ball is grounded with normal $\hat{n}$.
   - Cancel inward normal acceleration/velocity while letting the tangential component of gravity accelerate the ball down slopes, opposed by rolling resistance along the tangent.
   - In a V-valley, the feeler contacts both walls simultaneously, averaging $\hat{n}$ to straight up ($n_x \approx 0$) so lateral momentum bleeds off cleanly via friction.
4. **Guaranteed resting equilibrium (static friction + sleep hysteresis):**
   - **Static friction cone:** When grounded and $|\vec{v}| < v_{\text{stop}}$, check whether the slope is gentle enough to hold the ball: $|n_x| < \mu_s \cdot (-n_y)$. Flat floors and valleys satisfy this (`n_x ≈ 0`), whereas a steep ramp apex does not (so the ball rolls back down instead of freezing mid-ramp).
   - **Sleep counter:** Once grounded and below $v_{\text{stop}}$ (with static friction satisfied) for $K$ consecutive frames (e.g., 10–15 frames), snap $\vec{v} = (0, 0)$ and mark the ball **at rest**.

### Phased Rollout in `disks/golfpaint`
- **Phase 1 (Probe Demo — Done):** Visually verify `sprite_fb_repulsion` on hand-drawn shallow slopes, V-valleys, sharp spires, thin 1–2 px walls, and screen edges using the mouse cursor and transient vector line.
- **Phase 2 (Ball Physics Prototype — Done):** Substepped ball physics inside `golfpaint` using a pure, unit-tested `ball_physics.S` module before porting the gameplay and `video.imod` binding to Itty.

---

## 5. Phase 2 Settled Specification (`ball_physics.S` + Demo Integration)

### 3-Mask Sensor Configuration (All Configurable Constants)
- **`BALL_BRUSH` (`Brush 4`, `10×10`):** Hard contact detection and Bresenham depenetration.
- **`GROUND_BRUSH` (`Brush 5`, `12×12`, 1 px halo):** Grounded/touching predicate (eliminates hover and triggers wake-on-erase).
- **`FEELER_BRUSH` (`Brush 7`, `16×16`, 3 px halo):** Queried on bounce and while grounded to compute the smoothed unit surface normal $\hat{n}$ (falling back to `GROUND_BRUSH` or penetration normal if `FEELER_BRUSH` cancels to `(0, 0)`).

### Fixed-Point Units & Tunable Constants
- **`N_SUB = 8`** substeps per 60 Hz frame (480 Hz physics tick).
- **Position `(fx, fy)`:** Q21.11 (`2048 = 1 px`, ball center); integer center `cx = (fx + 1024) >> 11`, sprite top-left `sx = cx - 8`.
- **Velocity `(vx, vy)`:** Q24.8 (`256 = 1 px/frame = 60 px/s`). Each substep advances `fx += vx; fy += vy;` with zero shift or low-speed truncation.
- **Speed cap:** `V_MAX = 4096` (`16 px/frame` = `2 px/substep`, `960 px/s`), enforced radially via `draw_isqrt`.
- **Unit normal `(nx, ny)`:** Q1.8 (`256 = 1.0`), computed from `(rx, ry)` via `draw_isqrt`.
- **Initial tuning defaults** (all `#define` constants in `ball_physics.h` for easy iteration):
  - Gravity: `G_SUB = 4` (`32` Q24.8/frame = `0.125 px/frame²` ≈ `450 px/s²`).
  - Restitution: `RESTITUTION_Q8 = 166` (`e ≈ 0.65`), `V_BOUNCE_MIN = 192` (`0.75 px/frame`).
  - Impact tangential damping: `IMPACT_TANG_Q8 = 230` (`≈ 0.90`).
  - Rolling resistance: `ROLL_FRIC_SUB = 1` (or Q8 drag `254/256` per substep along tangent).
  - Sleep:
    - Fast flat-floor sleep: `V_STOP = 48` (`~0.19 px/frame`), static friction cone `MU_S_Q8 = 64` (`0.25`, `|nx| * 256 < MU_S_Q8 * (-ny)`), `SLEEP_FRAMES = 12` consecutive frames.
    - Displacement-windowed crevice sleep: while grounded with `|v| < 128` (`0.5 px/frame`), staying within a `3×3` pixel anchor box (`|dx|, |dy| <= 1`) for `STILL_FRAMES = 24` frames (`0.4 s`) enters sleep — handles wedged asymmetric crevices and 1–2 px micro-oscillation without false-sleeping at ramp apexes.
  - Depenetration cap: `MAX_DEPEN_STEPS = 8`.

### Bresenham Depenetration Semantics
- Walk `(sx, sy)` along the fixed initial `(rx, ry)` ray via integer Bresenham stepping, re-querying `sprite_fb_repulsion(ball_mask, ...)` after each step until `count == 0` or `MAX_DEPEN_STEPS` is reached.
- Update `(fx, fy)` by the integer displacement `(Δsx << 11, Δsy << 11)` so untouched axes retain their sub-pixel fraction (preventing slow horizontal rolling from stalling).
- If `rx == 0 && ry == 0` or the cap is exceeded without clearing, revert to the substep's prior clear `(fx, fy)` and zero velocity.

### Pure Module & Unit Test Plan
- **`disks/golfpaint/ball_physics.h` + `ball_physics.S`:** Pure RV32IMAC, zero BIOS/video dependencies, operating on a caller-owned `ball_state` struct (`fx, fy, vx, vy, grounded, sleeping, sleep_cnt, last_nx, last_ny`) plus `(fb, fb_width, fb_height, masks)`:
  - `ball_init(state, cx, cy)` — places ball at integer center `(cx, cy)` with zero velocity, awake.
  - `ball_hit(state, target_x, target_y)` — imparts velocity `v = (target - ball) * 16` (so a 256 px vector hits `V_MAX = 4096`), radially clamped to `V_MAX`, and wakes ball.
  - `ball_depenetrate(ball_mask, fb, w, h, sx, sy, rx, ry) -> (a0=new_sx, a1=new_sy, a2=cleared)` — Bresenham walk-out primitive.
  - `ball_step_frame(state, masks, fb, w, h)` — wake-on-erase check, `N_SUB` substeps, and per-frame sleep hysteresis.
- **`disks/golfpaint/ball_physics_test.S`** (wired into `disks/test_suite` Tier 1):
  - `ball_depenetrate` on floor, wall, 45° slope, and surrounded/cap-exceeded fallback.
  - Free-fall bounce and guaranteed sleep on a flat floor.
  - Wake-on-erase when floor pixels under a sleeping ball are cleared.
  - Rolling down a slope without stalling, and not sleeping on a steep ramp apex.
  - V-valley convergence to rest.
  - Anti-tunneling at `V_MAX` against a 1 px wall.
  - ABI preservation (`TEST_CALL`) and buffer canaries.

### Demo Integration (`golfpaint.S`)
- **Sprites:** Hardware Sprite 0 remains the XOR mouse cursor (with Phase 1's repulsion vector line still active); Hardware Sprite 1 renders the ball (`BALL_BRUSH`, `SPRITE_BLEND_XOR` so any overlap is immediately visible).
- **Startup & Controls:**
  - Startup: ball spawns at screen center `(320, 240)` and falls/bounces/settles on the bottom screen edge.
  - `d`: teleport ball to mouse cursor `(cur_x, cur_y)` with zero velocity and wake it.
  - `h`: hit ball toward mouse cursor (`v = dist * 16`, radially capped at `V_MAX = 4096`) and wake it.
- **Compact Dual HUD (row 58):** Shows both the cursor probe (`N/rx/ry`) and ball telemetry (`v`, `G`/`A` grounded/air, `S` sleeping) cleanly between `Pencil`/`Eraser` and `F1 for help`.
