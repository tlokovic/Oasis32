# Public ABI Headers (`include/abi/`)

Pure `#define` headers shared between user and internal code.

These define Oasis32's public memory map, `"OA32"` boot image header layout, BIOS `ecall` service IDs and error codes, virtual device geometry/flags, and hardware-independent keyboard keycodes. They use only `#define` integer/hex expressions and C-style comments so they can be shared directly as a single source of truth between RISC-V assembly (`.S`) and preprocessed linker scripts (`.ld.S`).
