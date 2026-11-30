# System Internals (`internal/`)

Everything "behind the curtain" of Oasis32: RP2350/Pico 2 silicon details, board wiring, internal architecture documentation, and the Flash-resident Stage-1 BIOS implementation.

Stage-2 user programs in [`disks/`](../disks/) must never depend on anything in this directory—they interact with the machine strictly through the public ABI in [`include/`](../include/) and [`docs/ProgrammersReference.md`](../docs/ProgrammersReference.md).
