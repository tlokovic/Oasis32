# Oasis32 — Internal Execution, Trap & `ecall` Architecture

> [!NOTE]
> This is an **inward-facing BIOS architecture reference** covering RP2350/Hazard3 M-mode execution, `mtvec` trap routing, `Xh3irq` interrupt handling, stack isolation, and `ecall` dispatcher internals (`internal/bios/src/abi_dispatch.S`, `internal/bios/src/boot.S`). For the public programmer contract (ISA, honor-system rules, `ecall` calling convention, error codes, and service IDs), see [`docs/ProgrammersReference.md`](../../docs/ProgrammersReference.md).

---

## 1. Privilege Mode & Core Allocation

* **Core 0 (Hazard3 RISC-V, M-Mode):** Executes both the Flash-resident BIOS and SRAM-loaded programs in unified **Machine Mode** (`hazard3-manual.pdf §3.1, p. 24`; `riscv-privileged.pdf §2.2, p. 15`). Isolation between user software and the BIOS is by architectural contract rather than MMU/PMP hardware traps.
* **Core 1 (Hidden Video Coprocessor):** Dedicated exclusively to the `640×480 @ 60 Hz` HSTX DMA scanline loop (see [`VideoArchitecture.md`](VideoArchitecture.md)). Because Core 1 handles all video timing autonomously, Core 0 experiences zero 31.75 µs scanline interrupt overhead.
* **Future U-Mode / PMP Path:** Because user software invokes BIOS services strictly via `ecall` and never embeds Flash or RP2350 MMIO addresses, Oasis32 retains a zero-ABI-break path to run user code in RISC-V **U-mode** with **PMP** (`riscv-privileged.pdf §3.7, p. 74`). *(RP2350 A2 silicon note: enabling PMP requires accounting for **`RP2350-E6`**, which swaps the `R` and `X` permission bits in `pmpcfg`—`rp2350-datasheet.pdf Appendix D, p. 1357`.)*

---

## 2. Trap Vector Architecture (`mtvec` Vectored Mode)

The BIOS owns `mtvec` exclusively, configuring **Vectored Mode (`MODE = 1`)** (`riscv-privileged.pdf §3.1.7, p. 45`) over a 256-byte-aligned table (`.text.mtvec`, uncompressed 4-byte `j` entries inside the first 4 KB of Flash; `internal/bios/src/abi_dispatch.S`):

```text
mtvec (MODE = 1, Vectored — __mtvec_base | 1)
  │
  ├── BASE + 0x00  (Synchronous Exceptions -> trap_sync_entry)
  │     ├── mcause == 11 (M-mode ecall) ──▶ Resident BIOS / OS ecall Dispatcher
  │     │     • Runs on caller's stack: pushes 16-byte frame (ra, mepc+4, mstatus)
  │     │     • Re-enables mstatus.MIE so Core 0 IRQs stay live during slow BIOS calls
  │     │     • a7 < 0x0100  -> linear li/beq dispatch chain -> BIOS service (or ERR_UNSUPPORTED)
  │     │     • a7 >= 0x0100 -> jalr to os_ecall_handler in USB DPRAM (or ERR_UNSUPPORTED if 0)
  │     │     • Masks MIE -> restores mepc, mstatus, ra, sp -> mret
  │     │
  │     └── Other mcause (faults) ────────▶ trap_fault
  │           • Switches sp to BIOS_CORE0_IRQ_STACK_TOP (0x2008_1000) in case user sp is corrupt
  │           • Prints "[BIOS FATAL] Unhandled sync trap: mcause=... mepc=... mtval=..." over UART0
  │           • Halts in a `wfi` loop until hardware Reset
  │
  ├── BASE + 0x2C  (Cause 11: MEIP / Hazard3 Xh3irq -> trap_meip_entry)
  │     • Swaps sp <-> mscratch (disjoint Bank 8 IRQ stack top = 0x2008_1000)
  │     • Saves 16 caller-saved GPRs (ra, t0-t6, a0-a7; 64-byte frame)
  │     • Runs with mstatus.MIE = 0 (non-nested, deterministic latency)
  │     • Polls CSR_MEINEXT in a loop:
  │         - IRQ_UART1    -> input_uart1_irq_handler  (CH9350 HID datagrams)
  │         - IRQ_TIMER0_0 -> input_timer0_irq_handler (keyboard typematic repeat)
  │     • Restores 16 GPRs -> swaps sp <-> mscratch -> mret
  │
  └── Other vector slots ─────────────────▶ trap_unhandled_irq (immediate mret)
```

---

## 3. Interrupt Ownership, Stack Isolation & `ecall` Re-Entrancy

### 3.1 RP2350 / Hazard3 IRQ Rules
* **Hazard3 `Xh3irq`:** RP2350 routes 52 external IRQs through Hazard3's custom interrupt CSRs (`meie`, `meip`, `meinext`, `meicontext`, `meiprio`; `hazard3-manual.pdf §4.1, pp. 38–43`). `trap_meip_entry` drains pending IRQs via `CSR_MEINEXT` (`(irq_num << 2)`, or bit 31 set when none remain).
* **APB Write-Flush Read:** Before exiting any APB peripheral ISR (such as `UART1` or `TIMER0`), the handler must perform a dummy read of the peripheral register to flush the RP2350's 2-cycle AHB-to-APB write buffer so the cleared interrupt does not spuriously re-fire on `mret` (`rp2350-datasheet.pdf §2.1.2, p. 28`).

### 3.2 Disjoint Bank 8 Stacks (`__core0_stack_top` vs. `mscratch`)
Non-striped Scratchpad SRAM Bank 8 (`0x2008_0000`–`0x2008_0FFF`, 4 KB; see [`MemoryMap.md`](MemoryMap.md#23-scratchpad-sram--banks-8--9-internalbiosincludebios_ramh)) is partitioned into two **disjoint** Core 0 BIOS stacks (`internal/bios/src/boot.S`):
1. **BIOS Foreground / Boot Stack (`__core0_stack_top = 0x2008_0C00` ↓, 3 KB):** Used during BIOS bring-up and the interactive boot menu, allowing Boot Menu Option 2 to stage incoming images across all 456 KB of User SRAM.
2. **Private Hardware IRQ Stack (`mscratch = BIOS_CORE0_IRQ_STACK_TOP = 0x2008_1000` ↓, 1 KB):** Swapped in on IRQ entry via `csrrw sp, mscratch, sp` (`riscv-privileged.pdf §3.1.10, p. 52`). Because `mstatus.MIE = 1` during both the BIOS boot menu and user execution, keeping the IRQ stack disjoint from both `__core0_stack_top` and the user stack guarantees zero stack collision—and user code never needs to reserve stack headroom for background interrupts.

### 3.3 Preemptible & Re-Entrant `ecall` Execution
* **Preemptible Slow BIOS Calls:** Hardware clears `mstatus.MIE` on `ecall` entry (`mcause = 11`). After saving `ra`, `mepc + 4`, and `mstatus` on the caller's stack (16 bytes), the dispatcher sets `mstatus.MIE = 1` before invoking the service. If a Core 0 peripheral IRQ (`UART1` or `TIMER0_0`) fires mid-SD-transfer, `trap_meip_entry` swaps onto `mscratch` with `MIE = 0`, services the hardware, and returns seamlessly to the in-progress BIOS call. Before `mret`, `ecall_return` clears `MIE` again so restoring `mepc`/`mstatus` is atomic with respect to IRQs.
* **Nested OS → BIOS `ecall`s:** Because the 16-byte trap frame (`ra`, `mepc + 4`, `mstatus`) lives on the caller's stack rather than in static global slots, an OS extension handler (`a7 >= 0x0100`, registered via `BIOS_SYS_SET_OS_ECALL_HANDLER` in USB DPRAM) can freely invoke BIOS services (`a7 < 0x0100`) via nested `ecall` instructions; each level pushes and unwinds its own frame cleanly.
