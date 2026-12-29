/*
 * Fast C99 RV32IMC accelerator for `midway/python/rv32_sim.py`.
 *
 * Build on Windows (MSVC x64):
 *   cl /O2 /LD /Fe:rv32_sim_fast.dll rv32_sim_fast.c
 * Build on Linux/macOS:
 *   cc -O3 -shared -fPIC -o rv32_sim_fast.so rv32_sim_fast.c
 *
 * Enforces the exact same architectural & ABI checks as `rv32_sim.py`:
 *   - Flat RAM `[load_addr, load_addr + ram_size)` with OOB & alignment traps
 *   - 16-byte `sp` alignment check on calls (`jal`/`jalr`/`c.jal`/`c.jalr`)
 *   - Full RV32IMC + `fence`/`fence.i` + `ecall` (yields to Python) / `ebreak`
 */

#include <stdint.h>
#include <stdio.h>
#include <string.h>

#ifdef _WIN32
#define RV32_EXPORT __declspec(dllexport)
#else
#define RV32_EXPORT __attribute__((visibility("default")))
#endif

#define RET_SENTINEL 0xFFFFFFF0u

#define STATUS_DONE  0
#define STATUS_ECALL 1
#define STATUS_TRAP  -1

typedef struct {
  uint32_t regs[32];
  uint32_t pc;
  uint32_t load_addr;
  uint32_t ram_size;
  uint64_t steps;
  uint64_t max_steps;
  int32_t  status;
  uint32_t trap_pc;
  char     trap_msg[128];
} Rv32State;

static inline int32_t sext32(uint32_t v, int bits) {
  int shift = 32 - bits;
  return (int32_t)(v << shift) >> shift;
}

static int trapf(Rv32State *st, uint32_t pc, const char *msg, uint32_t val) {
  st->status = STATUS_TRAP;
  st->trap_pc = pc;
  snprintf(st->trap_msg, sizeof(st->trap_msg), msg, val, pc);
  return STATUS_TRAP;
}

static int trap2(Rv32State *st, uint32_t pc, const char *msg, uint32_t a, uint32_t b) {
  st->status = STATUS_TRAP;
  st->trap_pc = pc;
  snprintf(st->trap_msg, sizeof(st->trap_msg), msg, a, b);
  return STATUS_TRAP;
}

RV32_EXPORT int32_t rv32_run(Rv32State *st, uint8_t *mem) {
  uint32_t *regs = st->regs;
  uint32_t pc = st->pc;
  const uint32_t load_addr = st->load_addr;
  const uint32_t ram_size = st->ram_size;
  const uint32_t ram_end = load_addr + ram_size;
  uint64_t steps = st->steps;
  const uint64_t max_steps = st->max_steps;

  while (pc != RET_SENTINEL) {
    if (steps >= max_steps) {
      st->pc = pc;
      st->steps = steps;
      st->status = STATUS_TRAP;
      st->trap_pc = pc;
      snprintf(st->trap_msg, sizeof(st->trap_msg),
               "step limit (%llu) exceeded at pc=0x%08X",
               (unsigned long long)max_steps, pc);
      return STATUS_TRAP;
    }
    steps++;

    if (pc & 1u) {
      st->pc = pc; st->steps = steps;
      return trapf(st, pc, "unaligned instruction fetch at 0x%08X (pc=0x%08X)", pc);
    }
    if (pc < load_addr || pc - load_addr + 2u > ram_size) {
      st->pc = pc; st->steps = steps;
      return trapf(st, pc, "OOB instruction fetch at 0x%08X (pc=0x%08X)", pc);
    }
    uint32_t off = pc - load_addr;
    uint16_t hw = (uint16_t)mem[off] | ((uint16_t)mem[off + 1u] << 8);

    if ((hw & 3u) != 3u) {
      /* --- 16-bit RV32C instruction --- */
      uint32_t next_pc = pc + 2u;
      uint32_t op = hw & 3u;
      uint32_t f3 = (hw >> 13) & 7u;

      if (op == 0u) {
        if (f3 == 0u) { /* c.addi4spn */
          uint32_t nzuimm = (((hw >> 6) & 1u) << 2)
                          | (((hw >> 5) & 1u) << 3)
                          | (((hw >> 11) & 3u) << 4)
                          | (((hw >> 7) & 0xFu) << 6);
          if (nzuimm == 0u) {
            st->pc = pc; st->steps = steps;
            return trap2(st, pc, "illegal compressed instruction 0x%04X at pc=0x%08X", hw, pc);
          }
          regs[8u + ((hw >> 2) & 7u)] = regs[2] + nzuimm;
        } else if (f3 == 2u) { /* c.lw */
          uint32_t rs1 = 8u + ((hw >> 7) & 7u);
          uint32_t rd  = 8u + ((hw >> 2) & 7u);
          uint32_t uimm = (((hw >> 6) & 1u) << 2)
                        | (((hw >> 10) & 7u) << 3)
                        | (((hw >> 5) & 1u) << 6);
          uint32_t addr = regs[rs1] + uimm;
          if (addr & 3u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "unaligned word read at 0x%08X (pc=0x%08X)", addr); }
          if (addr < load_addr || addr - load_addr + 4u > ram_size) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB word read at 0x%08X (pc=0x%08X)", addr); }
          uint32_t v;
          memcpy(&v, mem + (addr - load_addr), 4);
          regs[rd] = v;
        } else if (f3 == 6u) { /* c.sw */
          uint32_t rs1 = 8u + ((hw >> 7) & 7u);
          uint32_t rs2 = 8u + ((hw >> 2) & 7u);
          uint32_t uimm = (((hw >> 6) & 1u) << 2)
                        | (((hw >> 10) & 7u) << 3)
                        | (((hw >> 5) & 1u) << 6);
          uint32_t addr = regs[rs1] + uimm;
          if (addr & 3u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "unaligned word write at 0x%08X (pc=0x%08X)", addr); }
          if (addr < load_addr || addr - load_addr + 4u > ram_size) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB word write at 0x%08X (pc=0x%08X)", addr); }
          uint32_t v = regs[rs2];
          memcpy(mem + (addr - load_addr), &v, 4);
        } else {
          st->pc = pc; st->steps = steps;
          return trap2(st, pc, "illegal compressed instruction 0x%04X at pc=0x%08X", hw, pc);
        }
      } else if (op == 1u) {
        if (f3 == 0u) { /* c.nop / c.addi */
          uint32_t rd = (hw >> 7) & 0x1Fu;
          int32_t imm = sext32((((hw >> 12) & 1u) << 5) | ((hw >> 2) & 0x1Fu), 6);
          if (rd != 0u) regs[rd] += (uint32_t)imm;
        } else if (f3 == 1u || f3 == 5u) { /* c.jal / c.j */
          int32_t imm = sext32(
              (((hw >> 3) & 7u) << 1)
            | (((hw >> 11) & 1u) << 4)
            | (((hw >> 2) & 1u) << 5)
            | (((hw >> 7) & 1u) << 6)
            | (((hw >> 6) & 1u) << 7)
            | (((hw >> 9) & 3u) << 8)
            | (((hw >> 8) & 1u) << 10)
            | (((hw >> 12) & 1u) << 11), 12);
          if (f3 == 1u) {
            if (regs[2] & 0xFu) {
              st->pc = pc; st->steps = steps;
              return trap2(st, pc, "unaligned sp=0x%08X (not 16-byte aligned) at call pc=0x%08X", regs[2], pc);
            }
            regs[1] = next_pc;
          }
          next_pc = pc + (uint32_t)imm;
        } else if (f3 == 2u) { /* c.li */
          uint32_t rd = (hw >> 7) & 0x1Fu;
          int32_t imm = sext32((((hw >> 12) & 1u) << 5) | ((hw >> 2) & 0x1Fu), 6);
          if (rd != 0u) regs[rd] = (uint32_t)imm;
        } else if (f3 == 3u) { /* c.addi16sp / c.lui */
          uint32_t rd = (hw >> 7) & 0x1Fu;
          if (rd == 2u) {
            int32_t imm = sext32(
                (((hw >> 6) & 1u) << 4)
              | (((hw >> 2) & 1u) << 5)
              | (((hw >> 5) & 1u) << 6)
              | (((hw >> 3) & 3u) << 7)
              | (((hw >> 12) & 1u) << 9), 10);
            if (imm == 0) { st->pc = pc; st->steps = steps; return trapf(st, pc, "illegal c.addi16sp imm=0 at pc=0x%08X (0x%08X)", pc); }
            regs[2] += (uint32_t)imm;
          } else if (rd != 0u) {
            int32_t imm = sext32((((hw >> 12) & 1u) << 17) | (((hw >> 2) & 0x1Fu) << 12), 18);
            if (imm == 0) { st->pc = pc; st->steps = steps; return trapf(st, pc, "illegal c.lui imm=0 at pc=0x%08X (0x%08X)", pc); }
            regs[rd] = (uint32_t)imm;
          } else {
            st->pc = pc; st->steps = steps;
            return trap2(st, pc, "illegal compressed instruction 0x%04X at pc=0x%08X", hw, pc);
          }
        } else if (f3 == 4u) {
          uint32_t subop = (hw >> 10) & 3u;
          uint32_t rd = 8u + ((hw >> 7) & 7u);
          uint32_t bit12 = (hw >> 12) & 1u;
          uint32_t imm5 = (hw >> 2) & 0x1Fu;
          if (subop == 0u) {
            if (bit12) { st->pc = pc; st->steps = steps; return trapf(st, pc, "illegal c.srli shamt>=32 at pc=0x%08X (0x%08X)", pc); }
            regs[rd] >>= imm5;
          } else if (subop == 1u) {
            if (bit12) { st->pc = pc; st->steps = steps; return trapf(st, pc, "illegal c.srai shamt>=32 at pc=0x%08X (0x%08X)", pc); }
            regs[rd] = (uint32_t)((int32_t)regs[rd] >> imm5);
          } else if (subop == 2u) {
            int32_t imm = sext32((bit12 << 5) | imm5, 6);
            regs[rd] &= (uint32_t)imm;
          } else {
            if (bit12) { st->pc = pc; st->steps = steps; return trap2(st, pc, "illegal compressed instruction 0x%04X at pc=0x%08X", hw, pc); }
            uint32_t rs2 = 8u + ((hw >> 2) & 7u);
            uint32_t f2 = (hw >> 5) & 3u;
            if (f2 == 0u) regs[rd] -= regs[rs2];
            else if (f2 == 1u) regs[rd] ^= regs[rs2];
            else if (f2 == 2u) regs[rd] |= regs[rs2];
            else regs[rd] &= regs[rs2];
          }
        } else if (f3 == 6u || f3 == 7u) { /* c.beqz / c.bnez */
          uint32_t rs1 = 8u + ((hw >> 7) & 7u);
          int32_t imm = sext32(
              (((hw >> 3) & 3u) << 1)
            | (((hw >> 10) & 3u) << 3)
            | (((hw >> 2) & 1u) << 5)
            | (((hw >> 5) & 3u) << 6)
            | (((hw >> 12) & 1u) << 8), 9);
          int cond = (f3 == 6u) ? (regs[rs1] == 0u) : (regs[rs1] != 0u);
          if (cond) next_pc = pc + (uint32_t)imm;
        } else {
          st->pc = pc; st->steps = steps;
          return trap2(st, pc, "illegal compressed instruction 0x%04X at pc=0x%08X", hw, pc);
        }
      } else { /* op == 2 */
        if (f3 == 0u) { /* c.slli */
          uint32_t rd = (hw >> 7) & 0x1Fu;
          if ((hw >> 12) & 1u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "illegal c.slli shamt>=32 at pc=0x%08X (0x%08X)", pc); }
          uint32_t shamt = (hw >> 2) & 0x1Fu;
          if (rd != 0u) regs[rd] <<= shamt;
        } else if (f3 == 2u) { /* c.lwsp */
          uint32_t rd = (hw >> 7) & 0x1Fu;
          if (rd == 0u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "illegal c.lwsp rd=x0 at pc=0x%08X (0x%08X)", pc); }
          uint32_t uimm = (((hw >> 4) & 7u) << 2)
                        | (((hw >> 12) & 1u) << 5)
                        | (((hw >> 2) & 3u) << 6);
          uint32_t addr = regs[2] + uimm;
          if (addr & 3u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "unaligned word read at 0x%08X (pc=0x%08X)", addr); }
          if (addr < load_addr || addr - load_addr + 4u > ram_size) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB word read at 0x%08X (pc=0x%08X)", addr); }
          uint32_t v;
          memcpy(&v, mem + (addr - load_addr), 4);
          regs[rd] = v;
        } else if (f3 == 4u) { /* c.jr / c.mv / c.ebreak / c.jalr / c.add */
          uint32_t bit12 = (hw >> 12) & 1u;
          uint32_t rs1 = (hw >> 7) & 0x1Fu;
          uint32_t rs2 = (hw >> 2) & 0x1Fu;
          if (bit12 == 0u) {
            if (rs2 == 0u) {
              if (rs1 == 0u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "illegal c.jr rs1=x0 at pc=0x%08X (0x%08X)", pc); }
              next_pc = regs[rs1] & ~1u;
            } else {
              if (rs1 != 0u) regs[rs1] = regs[rs2];
            }
          } else {
            if (rs1 == 0u && rs2 == 0u) {
              st->pc = pc; st->steps = steps;
              return trapf(st, pc, "c.ebreak at pc=0x%08X (0x%08X)", pc);
            }
            if (rs2 == 0u) { /* c.jalr */
              if (regs[2] & 0xFu) {
                st->pc = pc; st->steps = steps;
                return trap2(st, pc, "unaligned sp=0x%08X (not 16-byte aligned) at call pc=0x%08X", regs[2], pc);
              }
              uint32_t target = regs[rs1] & ~1u;
              regs[1] = next_pc;
              next_pc = target;
            } else {
              if (rs1 != 0u) regs[rs1] += regs[rs2];
            }
          }
        } else if (f3 == 6u) { /* c.swsp */
          uint32_t rs2 = (hw >> 2) & 0x1Fu;
          uint32_t uimm = (((hw >> 9) & 0xFu) << 2) | (((hw >> 7) & 3u) << 6);
          uint32_t addr = regs[2] + uimm;
          if (addr & 3u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "unaligned word write at 0x%08X (pc=0x%08X)", addr); }
          if (addr < load_addr || addr - load_addr + 4u > ram_size) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB word write at 0x%08X (pc=0x%08X)", addr); }
          uint32_t v = regs[rs2];
          memcpy(mem + (addr - load_addr), &v, 4);
        } else {
          st->pc = pc; st->steps = steps;
          return trap2(st, pc, "illegal compressed instruction 0x%04X at pc=0x%08X", hw, pc);
        }
      }

      regs[0] = 0u;
      pc = next_pc;
      continue;
    }

    /* --- 32-bit RV32IM instruction --- */
    if (off + 4u > ram_size) {
      st->pc = pc; st->steps = steps;
      return trapf(st, pc, "OOB instruction fetch at 0x%08X (pc=0x%08X)", pc + 2u);
    }
    uint32_t insn = (uint32_t)hw
                  | ((uint32_t)mem[off + 2u] << 16)
                  | ((uint32_t)mem[off + 3u] << 24);
    uint32_t next_pc = pc + 4u;

    uint32_t opcode = insn & 0x7Fu;
    uint32_t rd  = (insn >> 7) & 0x1Fu;
    uint32_t f3  = (insn >> 12) & 7u;
    uint32_t rs1 = (insn >> 15) & 0x1Fu;
    uint32_t rs2 = (insn >> 20) & 0x1Fu;
    uint32_t f7  = (insn >> 25) & 0x7Fu;

    switch (opcode) {
      case 0x37u: /* LUI */
        regs[rd] = insn & 0xFFFFF000u;
        break;

      case 0x17u: /* AUIPC */
        regs[rd] = pc + (insn & 0xFFFFF000u);
        break;

      case 0x6Fu: { /* JAL */
        int32_t imm = sext32(
            (((insn >> 21) & 0x3FFu) << 1)
          | (((insn >> 20) & 1u) << 11)
          | (((insn >> 12) & 0xFFu) << 12)
          | (((insn >> 31) & 1u) << 20), 21);
        if (rd == 1u && (regs[2] & 0xFu)) {
          st->pc = pc; st->steps = steps;
          return trap2(st, pc, "unaligned sp=0x%08X (not 16-byte aligned) at call pc=0x%08X", regs[2], pc);
        }
        regs[rd] = next_pc;
        next_pc = pc + (uint32_t)imm;
        break;
      }

      case 0x67u: { /* JALR */
        if (f3 != 0u) { st->pc = pc; st->steps = steps; return trap2(st, pc, "illegal jalr funct3=%u at pc=0x%08X", f3, pc); }
        int32_t imm = (int32_t)insn >> 20;
        if (rd == 1u && (regs[2] & 0xFu)) {
          st->pc = pc; st->steps = steps;
          return trap2(st, pc, "unaligned sp=0x%08X (not 16-byte aligned) at call pc=0x%08X", regs[2], pc);
        }
        uint32_t target = (regs[rs1] + (uint32_t)imm) & ~1u;
        regs[rd] = next_pc;
        next_pc = target;
        break;
      }

      case 0x63u: { /* BRANCH */
        int32_t imm = sext32(
            (((insn >> 8) & 0xFu) << 1)
          | (((insn >> 25) & 0x3Fu) << 5)
          | (((insn >> 7) & 1u) << 11)
          | (((insn >> 31) & 1u) << 12), 13);
        uint32_t a = regs[rs1], b = regs[rs2];
        int take = 0;
        switch (f3) {
          case 0u: take = (a == b); break;
          case 1u: take = (a != b); break;
          case 4u: take = ((int32_t)a < (int32_t)b); break;
          case 5u: take = ((int32_t)a >= (int32_t)b); break;
          case 6u: take = (a < b); break;
          case 7u: take = (a >= b); break;
          default:
            st->pc = pc; st->steps = steps;
            return trap2(st, pc, "illegal branch funct3=%u at pc=0x%08X", f3, pc);
        }
        if (take) next_pc = pc + (uint32_t)imm;
        break;
      }

      case 0x03u: { /* LOAD */
        int32_t imm = (int32_t)insn >> 20;
        uint32_t addr = regs[rs1] + (uint32_t)imm;
        switch (f3) {
          case 0u: { /* lb */
            if (addr < load_addr || addr >= ram_end) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB byte read at 0x%08X (pc=0x%08X)", addr); }
            regs[rd] = (uint32_t)(int32_t)(int8_t)mem[addr - load_addr];
            break;
          }
          case 1u: { /* lh */
            if (addr & 1u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "unaligned halfword read at 0x%08X (pc=0x%08X)", addr); }
            if (addr < load_addr || addr - load_addr + 2u > ram_size) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB halfword read at 0x%08X (pc=0x%08X)", addr); }
            int16_t v;
            memcpy(&v, mem + (addr - load_addr), 2);
            regs[rd] = (uint32_t)(int32_t)v;
            break;
          }
          case 2u: { /* lw */
            if (addr & 3u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "unaligned word read at 0x%08X (pc=0x%08X)", addr); }
            if (addr < load_addr || addr - load_addr + 4u > ram_size) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB word read at 0x%08X (pc=0x%08X)", addr); }
            uint32_t v;
            memcpy(&v, mem + (addr - load_addr), 4);
            regs[rd] = v;
            break;
          }
          case 4u: { /* lbu */
            if (addr < load_addr || addr >= ram_end) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB byte read at 0x%08X (pc=0x%08X)", addr); }
            regs[rd] = (uint32_t)mem[addr - load_addr];
            break;
          }
          case 5u: { /* lhu */
            if (addr & 1u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "unaligned halfword read at 0x%08X (pc=0x%08X)", addr); }
            if (addr < load_addr || addr - load_addr + 2u > ram_size) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB halfword read at 0x%08X (pc=0x%08X)", addr); }
            uint16_t v;
            memcpy(&v, mem + (addr - load_addr), 2);
            regs[rd] = (uint32_t)v;
            break;
          }
          default:
            st->pc = pc; st->steps = steps;
            return trap2(st, pc, "illegal load funct3=%u at pc=0x%08X", f3, pc);
        }
        break;
      }

      case 0x23u: { /* STORE */
        int32_t imm = sext32(((insn >> 7) & 0x1Fu) | (((insn >> 25) & 0x7Fu) << 5), 12);
        uint32_t addr = regs[rs1] + (uint32_t)imm;
        switch (f3) {
          case 0u: { /* sb */
            if (addr < load_addr || addr >= ram_end) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB byte write at 0x%08X (pc=0x%08X)", addr); }
            mem[addr - load_addr] = (uint8_t)regs[rs2];
            break;
          }
          case 1u: { /* sh */
            if (addr & 1u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "unaligned halfword write at 0x%08X (pc=0x%08X)", addr); }
            if (addr < load_addr || addr - load_addr + 2u > ram_size) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB halfword write at 0x%08X (pc=0x%08X)", addr); }
            uint16_t v = (uint16_t)regs[rs2];
            memcpy(mem + (addr - load_addr), &v, 2);
            break;
          }
          case 2u: { /* sw */
            if (addr & 3u) { st->pc = pc; st->steps = steps; return trapf(st, pc, "unaligned word write at 0x%08X (pc=0x%08X)", addr); }
            if (addr < load_addr || addr - load_addr + 4u > ram_size) { st->pc = pc; st->steps = steps; return trapf(st, pc, "OOB word write at 0x%08X (pc=0x%08X)", addr); }
            uint32_t v = regs[rs2];
            memcpy(mem + (addr - load_addr), &v, 4);
            break;
          }
          default:
            st->pc = pc; st->steps = steps;
            return trap2(st, pc, "illegal store funct3=%u at pc=0x%08X", f3, pc);
        }
        break;
      }

      case 0x13u: { /* OP-IMM */
        int32_t imm = (int32_t)insn >> 20;
        uint32_t a = regs[rs1];
        switch (f3) {
          case 0u: regs[rd] = a + (uint32_t)imm; break;
          case 2u: regs[rd] = ((int32_t)a < imm) ? 1u : 0u; break;
          case 3u: regs[rd] = (a < (uint32_t)imm) ? 1u : 0u; break;
          case 4u: regs[rd] = a ^ (uint32_t)imm; break;
          case 6u: regs[rd] = a | (uint32_t)imm; break;
          case 7u: regs[rd] = a & (uint32_t)imm; break;
          case 1u:
            if (f7 != 0u) { st->pc = pc; st->steps = steps; return trap2(st, pc, "illegal slli funct7=0x%02X at pc=0x%08X", f7, pc); }
            regs[rd] = a << rs2;
            break;
          case 5u:
            if (f7 == 0x00u) regs[rd] = a >> rs2;
            else if (f7 == 0x20u) regs[rd] = (uint32_t)((int32_t)a >> rs2);
            else { st->pc = pc; st->steps = steps; return trap2(st, pc, "illegal shift-imm funct7=0x%02X at pc=0x%08X", f7, pc); }
            break;
        }
        break;
      }

      case 0x33u: { /* OP / MULDIV */
        uint32_t a = regs[rs1], b = regs[rs2];
        if (f7 == 0x01u) { /* RV32M */
          switch (f3) {
            case 0u: regs[rd] = (uint32_t)((int32_t)a * (int32_t)b); break;
            case 1u: regs[rd] = (uint32_t)(((int64_t)(int32_t)a * (int64_t)(int32_t)b) >> 32); break;
            case 2u: regs[rd] = (uint32_t)(((int64_t)(int32_t)a * (int64_t)(uint64_t)b) >> 32); break;
            case 3u: regs[rd] = (uint32_t)(((uint64_t)a * (uint64_t)b) >> 32); break;
            case 4u: {
              int32_t sa = (int32_t)a, sb = (int32_t)b;
              if (sb == 0) regs[rd] = 0xFFFFFFFFu;
              else if (sa == INT32_MIN && sb == -1) regs[rd] = 0x80000000u;
              else regs[rd] = (uint32_t)(sa / sb);
              break;
            }
            case 5u: regs[rd] = (b == 0u) ? 0xFFFFFFFFu : (a / b); break;
            case 6u: {
              int32_t sa = (int32_t)a, sb = (int32_t)b;
              if (sb == 0) regs[rd] = a;
              else if (sa == INT32_MIN && sb == -1) regs[rd] = 0u;
              else regs[rd] = (uint32_t)(sa % sb);
              break;
            }
            case 7u: regs[rd] = (b == 0u) ? a : (a % b); break;
          }
        } else if (f7 == 0x00u) {
          switch (f3) {
            case 0u: regs[rd] = a + b; break;
            case 1u: regs[rd] = a << (b & 31u); break;
            case 2u: regs[rd] = ((int32_t)a < (int32_t)b) ? 1u : 0u; break;
            case 3u: regs[rd] = (a < b) ? 1u : 0u; break;
            case 4u: regs[rd] = a ^ b; break;
            case 5u: regs[rd] = a >> (b & 31u); break;
            case 6u: regs[rd] = a | b; break;
            case 7u: regs[rd] = a & b; break;
          }
        } else if (f7 == 0x20u) {
          if (f3 == 0u) regs[rd] = a - b;
          else if (f3 == 5u) regs[rd] = (uint32_t)((int32_t)a >> (b & 31u));
          else { st->pc = pc; st->steps = steps; return trap2(st, pc, "illegal OP funct7=0x20 funct3=%u at pc=0x%08X", f3, pc); }
        } else {
          st->pc = pc; st->steps = steps;
          return trap2(st, pc, "illegal OP funct7=0x%02X at pc=0x%08X", f7, pc);
        }
        break;
      }

      case 0x0Fu: /* FENCE / FENCE.I */
        if (f3 != 0u && f3 != 1u) {
          st->pc = pc; st->steps = steps;
          return trap2(st, pc, "illegal MISC-MEM funct3=%u at pc=0x%08X", f3, pc);
        }
        break;

      case 0x73u: /* SYSTEM */
        if (insn == 0x00000073u) { /* ecall -> yield to Python handler */
          regs[0] = 0u;
          st->pc = next_pc;
          st->steps = steps;
          st->status = STATUS_ECALL;
          st->trap_pc = pc;
          return STATUS_ECALL;
        }
        if (insn == 0x00100073u) { /* ebreak */
          st->pc = pc; st->steps = steps;
          return trapf(st, pc, "ebreak at pc=0x%08X (0x%08X)", pc);
        }
        st->pc = pc; st->steps = steps;
        return trap2(st, pc, "unsupported SYSTEM instruction 0x%08X at pc=0x%08X", insn, pc);

      default:
        st->pc = pc; st->steps = steps;
        return trap2(st, pc, "illegal instruction 0x%08X at pc=0x%08X", insn, pc);
    }

    regs[0] = 0u;
    pc = next_pc;
  }

  st->pc = pc;
  st->steps = steps;
  st->status = STATUS_DONE;
  return STATUS_DONE;
}
