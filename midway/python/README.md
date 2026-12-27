# Midway Python Reference Implementation

Host-side reference implementation of **Midway Core** and **Midway Plus**,
plus the shared `.mwtest` conformance test driver and host-only `gas` ISA
vector generator.

Planned modules (see `../TASKS.md`):
- `mw_test.py` — `.mwtest` conformance test runner
- `gen_isa_vectors.py` — host-only script using `riscv32-unknown-elf-as` to bake `../tests/isa.mwtest`
- `mwa.py` (and `midway_core/` package) — Midway Core assembler (`RV32IMAC_Zifencei`)
- `mwc.py` (and `midway_plus/` package) — Midway Plus front-end lowering `.mw` -> `.core.mw`
