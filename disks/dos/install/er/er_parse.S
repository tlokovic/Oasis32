/*
 * ============================================================================
 * Oasis32 `er` Error Browser — Pure Line Indexing, Location Parser & Formatter
 * ============================================================================
 * Zero BIOS, DOS, OAFS, or VRAM dependencies; zero `.bss` state.
 * Every function sits in its own `.section .text.<name>` for `--gc-sections`.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "strings.h"
#include "er_parse.h"

/* ============================================================================
 * er_index_lines(a0=buf, a1=buf_len, a2=line_tbl, a3=max_lines)
 *   -> a0=line_count (0..max_lines)
 * ============================================================================ */
.section .text.er_index_lines, "ax", @progbits
.global er_index_lines
.type   er_index_lines, @function
er_index_lines:
    li      t0, 0                           /* t0 = count */
    beqz    a1, .Leil_done
    beqz    a3, .Leil_done

    li      t1, 0                           /* t1 = pos (offset from buf) */
    li      t5, '\n'
    li      t6, '\r'

.Leil_line:
    bgeu    t1, a1, .Leil_done
    bgeu    t0, a3, .Leil_done
    mv      t2, t1                          /* t2 = line_start */

.Leil_scan:
    bgeu    t1, a1, .Leil_emit_eof
    add     t3, a0, t1
    lbu     t4, 0(t3)
    beq     t4, t5, .Leil_emit_nl
    addi    t1, t1, 1
    j       .Leil_scan

.Leil_emit_nl:
    sub     t3, t1, t2                      /* raw_len */
    addi    t1, t1, 1                       /* skip '\n' */
    j       .Leil_strip_cr

.Leil_emit_eof:
    sub     t3, t1, t2                      /* raw_len */

.Leil_strip_cr:
    beqz    t3, .Leil_store
    add     t4, t2, t3
    addi    t4, t4, -1
    add     t4, a0, t4
    lbu     t4, 0(t4)
    bne     t4, t6, .Leil_store
    addi    t3, t3, -1                      /* strip single trailing '\r' */

.Leil_store:
    sw      t2, ER_LINE_OFF_OFF(a2)
    sw      t3, ER_LINE_OFF_LEN(a2)
    addi    a2, a2, ER_LINE_SIZE
    addi    t0, t0, 1
    j       .Leil_line

.Leil_done:
    mv      a0, t0
    ret
.size er_index_lines, . - er_index_lines


/* ============================================================================
 * er_parse_loc(a0=line_ptr, a1=line_len)
 *   -> a0=line_num (>=1, or 0), a1=path_ptr (or 0), a2=path_len (or 0)
 * ============================================================================
 * Matches end-of-line `at <file>:<line>` (pure leaf; preserves s0-s11).
 * ============================================================================ */
.section .text.er_parse_loc, "ax", @progbits
.global er_parse_loc
.type   er_parse_loc, @function
er_parse_loc:
    beqz    a0, .Lepl_none
    beqz    a1, .Lepl_none

    add     t0, a0, a1                      /* t0 = end */
    mv      t1, t0                          /* t1 = p (scan digits backward) */
    li      t2, '0'
    li      t3, '9'

.Lepl_scan_dig:
    bleu    t1, a0, .Lepl_none              /* reached start without ':' */
    lbu     t4, -1(t1)
    bltu    t4, t2, .Lepl_chk_colon
    bgtu    t4, t3, .Lepl_chk_colon
    addi    t1, t1, -1
    j       .Lepl_scan_dig

.Lepl_chk_colon:
    beq     t1, t0, .Lepl_none              /* zero trailing digits */
    li      t5, ':'
    bne     t4, t5, .Lepl_none              /* char before digits != ':' */
    addi    t5, t1, -1                      /* t5 = colon_ptr */

    /* Parse positive u32 decimal in [t1, t0) -> a4 = line_num */
    li      a4, 0
    li      a5, 10
    li      a6, 429496729
.Lepl_parse_u32:
    bgeu    t1, t0, .Lepl_u32_done
    lbu     t4, 0(t1)
    addi    t4, t4, -'0'
    bgtu    a4, a6, .Lepl_none              /* overflow */
    mul     t6, a4, a5
    add     a4, t6, t4
    bltu    a4, t6, .Lepl_none              /* overflow past UINT32_MAX */
    addi    t1, t1, 1
    j       .Lepl_parse_u32

.Lepl_u32_done:
    beqz    a4, .Lepl_none                  /* line 0 is invalid */

    /* Scan forward from line_ptr for the last `(SOL|ws) "at" ws+` before colon_ptr (t5) */
    mv      t1, a0                          /* t1 = q */
    li      a3, 0                           /* a3 = best_path (0 = none) */
    li      t2, ' '
    li      t3, '\t'

.Lepl_find_at:
    addi    t6, t1, 2
    bgeu    t6, t5, .Lepl_at_done           /* need at least "at" + ws before colon */

    /* Check boundary before q: q == line_ptr or *(q-1) is space/tab */
    beq     t1, a0, .Lepl_chk_at
    lbu     t4, -1(t1)
    beq     t4, t2, .Lepl_chk_at
    bne     t4, t3, .Lepl_next_q

.Lepl_chk_at:
    lbu     t4, 0(t1)
    li      t6, 'a'
    bne     t4, t6, .Lepl_next_q
    lbu     t4, 1(t1)
    li      t6, 't'
    bne     t4, t6, .Lepl_next_q
    lbu     t4, 2(t1)
    beq     t4, t2, .Lepl_skip_ws
    bne     t4, t3, .Lepl_next_q

.Lepl_skip_ws:
    addi    t1, t1, 3
.Lepl_ws_loop:
    bgeu    t1, t5, .Lepl_at_done
    lbu     t4, 0(t1)
    beq     t4, t2, .Lepl_ws_adv
    bne     t4, t3, .Lepl_record_path
.Lepl_ws_adv:
    addi    t1, t1, 1
    j       .Lepl_ws_loop

.Lepl_record_path:
    mv      a3, t1                          /* best_path = first non-ws after "at " */
    j       .Lepl_find_at                   /* keep scanning for any later "at " */

.Lepl_next_q:
    addi    t1, t1, 1
    j       .Lepl_find_at

.Lepl_at_done:
    beqz    a3, .Lepl_none
    sub     a2, t5, a3                      /* path_len = colon_ptr - best_path (>= 1) */
    mv      a1, a3                          /* path_ptr */
    mv      a0, a4                          /* line_num */
    ret

.Lepl_none:
    li      a0, 0
    li      a1, 0
    li      a2, 0
    ret
.size er_parse_loc, . - er_parse_loc


/* ============================================================================
 * er_format_ed_cmd(a0=dst, a1=dst_cap, a2=path_ptr, a3=path_len, a4=line_num)
 *   -> a0=total_len (>0, incl. '\n', NUL-terminated) or ERR_INVALID_ARG (-2)
 * ============================================================================
 * Formats `ed --gotoline <line_num> "<escaped_path>"\n` enforcing the 127-char
 * DOS `/sys/cmdqueue` line limit (excluding '\n') and `dst_cap` (incl. NUL).
 * ============================================================================ */
.section .text.er_format_ed_cmd, "ax", @progbits
.global er_format_ed_cmd
.type   er_format_ed_cmd, @function
er_format_ed_cmd:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    /* Local 16-byte decimal scratch buffer at 0(sp)..15(sp) */

    beqz    a0, .Lfec_err
    beqz    a2, .Lfec_err
    beqz    a3, .Lfec_err
    beqz    a4, .Lfec_err

    /* Effective max command bytes (excl. '\n' and NUL) = min(127, dst_cap - 2) */
    li      t0, 2
    bltu    a1, t0, .Lfec_err
    addi    s1, a1, -2                      /* s1 = max_cmd_bytes */
    li      t0, ER_CMD_MAX_LEN
    bleu    s1, t0, .Lfec_cap_ok
    mv      s1, t0
.Lfec_cap_ok:
    mv      s0, a0                          /* s0 = dst */
    mv      s2, a2                          /* s2 = path_ptr */
    mv      s3, a3                          /* s3 = path_len */

    /* Format line_num into 0(sp) */
    mv      a0, a4
    mv      a1, sp
    li      a2, 16
    call    str_u32_to_dec
    bltz    a0, .Lfec_err
    mv      s4, a0                          /* s4 = dec_len */

    /* Compute needed prefix len = 14 ("ed --gotoline ") + dec_len + 2 (" \"") */
    addi    t0, s4, 16
    bgtu    t0, s1, .Lfec_err

    /* Copy "ed --gotoline " */
    mv      t1, s0                          /* t1 = out cursor */
    la      t2, .Lfec_pfx
.Lfec_cpy_pfx:
    lbu     t3, 0(t2)
    beqz    t3, .Lfec_cpy_dec
    sb      t3, 0(t1)
    addi    t1, t1, 1
    addi    t2, t2, 1
    j       .Lfec_cpy_pfx

.Lfec_cpy_dec:
    mv      t2, sp
.Lfec_dec_loop:
    lbu     t3, 0(t2)
    beqz    t3, .Lfec_open_q
    sb      t3, 0(t1)
    addi    t1, t1, 1
    addi    t2, t2, 1
    j       .Lfec_dec_loop

.Lfec_open_q:
    li      t3, ' '
    sb      t3, 0(t1)
    li      t3, '"'
    sb      t3, 1(t1)
    addi    t1, t1, 2

    /* Copy path_ptr[0..path_len-1] with DOS double-quote escaping */
    add     t4, s0, s1                      /* t4 = cmd_limit (excl. closing '"'?) */
    addi    t4, t4, -1                      /* reserve 1 byte for closing '"' */
    add     t5, s2, s3                      /* t5 = path_end */
    mv      t2, s2                          /* t2 = path cursor */

.Lfec_path_loop:
    bgeu    t2, t5, .Lfec_close_q
    lbu     t3, 0(t2)
    beqz    t3, .Lfec_err                   /* NUL illegal in path */
    li      t6, '"'
    beq     t3, t6, .Lfec_esc_self
    li      t6, '\\'
    beq     t3, t6, .Lfec_esc_self
    li      t6, '\t'
    beq     t3, t6, .Lfec_esc_tab
    bgeu    t1, t4, .Lfec_err
    sb      t3, 0(t1)
    addi    t1, t1, 1
    addi    t2, t2, 1
    j       .Lfec_path_loop

.Lfec_esc_tab:
    li      t3, 't'
.Lfec_esc_self:
    addi    t6, t1, 1
    bgeu    t6, t4, .Lfec_err               /* need 2 bytes */
    li      t6, '\\'
    sb      t6, 0(t1)
    sb      t3, 1(t1)
    addi    t1, t1, 2
    addi    t2, t2, 1
    j       .Lfec_path_loop

.Lfec_close_q:
    li      t3, '"'
    sb      t3, 0(t1)
    li      t3, '\n'
    sb      t3, 1(t1)
    sb      zero, 2(t1)
    addi    t1, t1, 2
    sub     a0, t1, s0                      /* total_len (incl. '\n') */
    j       .Lfec_ret

.Lfec_err:
    li      a0, ERR_INVALID_ARG

.Lfec_ret:
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size er_format_ed_cmd, . - er_format_ed_cmd

.section .rodata.er_format_ed_cmd, "a", @progbits
.Lfec_pfx:  .asciz "ed --gotoline "
