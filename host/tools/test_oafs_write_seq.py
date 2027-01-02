#!/usr/bin/env python3
"""Unit & integration tests for OAFS v2 `OAFS_WRITE_SEQ` (`o32/lib/oafs.mw`).

Exercises real compiled RV32 `o32/lib/oafs.mw` code inside `DosSim` over
`VirtualOafsDisk`, plus real DOS `touch.oex` and `mkdos` read-only volumes:
  - Superblock lease batching (+64) across `oafs_disk_format` / `oafs_disk_open`
  - Read-only session performs zero superblock writes
  - Create / write / truncate / touch stamping & O(1) streaming amortization
  - Interleaved writers to two files in the same directory
  - `oafs_dir_move` preserving `write_seq` and open `OafsFile` validity
  - Saturation at `0xFFFF_FFFF` without wrap or file corruption
  - Programmatic stat exposure (`OafsInfo`, `OafsDiskInfo`, `oafs_file_get_write_seq`)
  - Real `touch <existing_file>` advancing `write_seq` without altering contents
"""

from __future__ import annotations

import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "host" / "tools"))
sys.path.insert(0, str(REPO_ROOT / "host" / "midway" / "python"))

from dos_sim import DosSim, INSTALL_FS_SUPER_LBA, USER_FS_SUPER_LBA, VirtualOafsDisk  # noqa: E402

MWC = REPO_ROOT / "host" / "midway" / "python" / "mwc.py"


def _compile_mw(src: str, tmp_dir: Path, name: str) -> Path:
    mw = tmp_dir / f"{name}.mw"
    mw.write_text(src, encoding="utf-8")
    proc = subprocess.run(
        [
            sys.executable,
            str(MWC),
            "-I",
            str(REPO_ROOT / "o32" / "lib"),
            "--out-dir",
            str(tmp_dir),
            str(mw),
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"failed to compile {name}.mw:\n{proc.stdout}\n{proc.stderr}")
    return tmp_dir / f"{name}.oex"


def _compile_tool_if_needed(rel_mw: str, rel_out: str) -> Path:
    built = REPO_ROOT / rel_out
    if built.is_file():
        return built
    proc = subprocess.run(
        [sys.executable, str(MWC), str(REPO_ROOT / rel_mw)],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"failed to compile {rel_mw}: {proc.stderr}")
    return built


_OAFS_WRITE_SEQ_TEST_MW = """\
bios @import "bios/bios.mw"
dos  @import "dos/dos.mw"
oaex @import "dos/oaex.mw"
oafs @import "oafs.mw"

app_bss @at ? @align 4 {
  @static disk: oafs::OafsDisk
  @static buf:  [u8; 600]
}

main @at ? @align 4 {
  @fn fail(code: i32) -> i32 {
    return code;
  }

  @fn entry() -> i32 {
    let p: *u32 = u32_to_ptr(*u32, memmap::bss::start);
    let end: *u32 = u32_to_ptr(*u32, memmap::bss::end);
    while p < end {
      *p = 0;
      p = p + 1;
    }

    let disk: *oafs::OafsDisk = &app_bss::disk;
    let root: oafs::OafsFile;
    let dinfo: oafs::OafsDiskInfo;
    let info: oafs::OafsInfo;
    let f1: oafs::OafsFile;
    let f2: oafs::OafsFile;
    let seq: u32 = 0;

    // 1. Fresh format: super.write_seq == 0
    if oafs::oafs_disk_format(disk, dos::USER_FS_SUPER_LBA, 1024, "SEQTEST") < 0 {
      return fail(1);
    }
    if oafs::oafs_disk_get_info(disk, null, &dinfo) < 0 || dinfo.write_seq != 0 {
      return fail(2);
    }

    // Re-open read-only session: zero mutations -> super.write_seq stays 0
    if oafs::oafs_disk_open(disk, dos::USER_FS_SUPER_LBA) < 0 {
      return fail(3);
    }
    if oafs::oafs_disk_get_info(disk, null, &dinfo) < 0 || dinfo.write_seq != 0 {
      return fail(4);
    }
    if oafs::oafs_file_open_root(disk, &root) < 0 {
      return fail(5);
    }

    // 2. Create f1: seq == 1, superblock leases +64 (write_seq == 64)
    if oafs::oafs_dir_create(&root, &f1, "f1.txt", 0, 0) < 0 {
      return fail(6);
    }
    if oafs::oafs_file_get_write_seq(&f1, &seq) < 0 || seq != 1 {
      return fail(7);
    }
    if oafs::oafs_disk_get_info(disk, null, &dinfo) < 0 || dinfo.write_seq != 64 {
      return fail(8);
    }

    // 3. Consecutive streaming writes to f1: amortized (stays seq == 1)
    let i: u32 = 0;
    while i < 600 {
      app_bss::buf[i] = trunc(u8, i);
      i += 1;
    }
    if oafs::oafs_file_write(&f1, &app_bss::buf[0], 100) != 100 {
      return fail(9);
    }
    if oafs::oafs_file_write(&f1, &app_bss::buf[100], 500) != 500 {
      return fail(10);
    }
    if oafs::oafs_file_get_write_seq(&f1, &seq) < 0 || seq != 1 {
      return fail(11);
    }

    // 4. Create f2 (seq == 2), then write to f1 again -> f1 advances to seq == 3
    if oafs::oafs_dir_create(&root, &f2, "f2.txt", 0, 0) < 0 {
      return fail(12);
    }
    if oafs::oafs_file_get_write_seq(&f2, &seq) < 0 || seq != 2 {
      return fail(13);
    }
    // Overwrite non-head block of f1 (at offset 500, > 492) without appending
    if oafs::oafs_file_seek(&f1, 500, oafs::OAFS_SEEK_SET, null) < 0 {
      return fail(14);
    }
    if oafs::oafs_file_write(&f1, &app_bss::buf[0], 10) != 10 {
      return fail(15);
    }
    if oafs::oafs_file_get_write_seq(&f1, &seq) < 0 || seq != 3 {
      return fail(16);
    }

    // 5. No-op truncate at EOF does not bump; real truncate bumps (after f2 write)
    if oafs::oafs_file_seek(&f1, 0, oafs::OAFS_SEEK_END, null) < 0 {
      return fail(17);
    }
    if oafs::oafs_file_write(&f2, &app_bss::buf[0], 4) != 4 {
      return fail(18);
    }
    // f2 is now seq == 4
    if oafs::oafs_file_get_write_seq(&f2, &seq) < 0 || seq != 4 {
      return fail(19);
    }
    // No-op truncate on f1 at EOF -> still seq == 3
    if oafs::oafs_file_truncate(&f1) < 0 {
      return fail(20);
    }
    if oafs::oafs_file_get_write_seq(&f1, &seq) < 0 || seq != 3 {
      return fail(21);
    }
    // Real truncate on f1 to 500 B (tail block shrink, no blocks freed) -> seq == 5
    if oafs::oafs_file_seek(&f1, 500, oafs::OAFS_SEEK_SET, null) < 0 {
      return fail(22);
    }
    if oafs::oafs_file_truncate(&f1) < 0 {
      return fail(23);
    }
    if oafs::oafs_file_get_write_seq(&f1, &seq) < 0 || seq != 5 {
      return fail(24);
    }

    // 6. oafs_file_touch unconditionally bumps seq (5 -> 6)
    if oafs::oafs_file_touch(&f1) < 0 {
      return fail(25);
    }
    if oafs::oafs_file_get_write_seq(&f1, &seq) < 0 || seq != 6 {
      return fail(26);
    }

    // 7. oafs_dir_move preserves write_seq and leaves open f1 valid for writing
    let sub: oafs::OafsFile;
    if oafs::oafs_dir_create(&root, &sub, "sub", oafs::OAFS_FLAG_DIR, 0) < 0 {
      return fail(27);
    }
    // sub creation bumped seq to 7; move f1 into sub
    if oafs::oafs_dir_move(&root, "f1.txt", &sub, "moved.txt") < 0 {
      return fail(28);
    }
    let f1_reopen: oafs::OafsFile;
    if oafs::oafs_dir_open(&sub, &f1_reopen, "moved.txt", &info) < 0 {
      return fail(29);
    }
    if info.write_seq != 6 {
      return fail(30);
    }
    // Writing through original handle f1 still works and advances seq to 8
    if oafs::oafs_file_write(&f1, &app_bss::buf[0], 4) != 4 {
      return fail(31);
    }
    if oafs::oafs_dir_open(&sub, &f1_reopen, "moved.txt", &info) < 0 || info.write_seq != 8 {
      return fail(32);
    }

    // 8. Exhaust lease 64 -> 65th mutation leases 128
    let k: u32 = 0;
    while k < 56 {
      if oafs::oafs_file_touch(&f2) < 0 {
        return fail(33);
      }
      k += 1;
    }
    // Now at seq == 64, super.write_seq still == 64
    if oafs::oafs_file_get_write_seq(&f2, &seq) < 0 || seq != 64 {
      return fail(34);
    }
    if oafs::oafs_disk_get_info(disk, null, &dinfo) < 0 || dinfo.write_seq != 64 {
      return fail(35);
    }
    // 65th -> seq == 65, super.write_seq == 128
    if oafs::oafs_file_touch(&f2) < 0 {
      return fail(36);
    }
    if oafs::oafs_file_get_write_seq(&f2, &seq) < 0 || seq != 65 {
      return fail(37);
    }
    if oafs::oafs_disk_get_info(disk, null, &dinfo) < 0 || dinfo.write_seq != 128 {
      return fail(38);
    }

    // 9. Re-open disk: next mutation starts at 129 and leases 192
    if oafs::oafs_disk_open(disk, dos::USER_FS_SUPER_LBA) < 0 {
      return fail(39);
    }
    if oafs::oafs_file_open_root(disk, &root) < 0 {
      return fail(40);
    }
    if oafs::oafs_dir_open(&root, &f2, "f2.txt", &info) < 0 || info.write_seq != 65 {
      return fail(41);
    }
    if oafs::oafs_file_touch(&f2) < 0 {
      return fail(42);
    }
    if oafs::oafs_file_get_write_seq(&f2, &seq) < 0 || seq != 129 {
      return fail(43);
    }
    if oafs::oafs_disk_get_info(disk, null, &dinfo) < 0 || dinfo.write_seq != 192 {
      return fail(44);
    }

    return 0;
  }
}

memmap @at dos::memmap::tpa::start..dos::memmap::tpa::end {
  app {
    @place main
    @place oafs::extra
    @place oafs::code
    @align 4
  }
  bss @align 4 {
    @place app_bss
    @align 4
  }
  stack @at ..dos::memmap::tpa::end {}
}

exe @at 0 {
  @inst oaex::exe_file(memmap::app, main::entry)
}
@output "oafs_seq_test.oex" exe
"""


_OAFS_SATURATION_TEST_MW = """\
bios @import "bios/bios.mw"
dos  @import "dos/dos.mw"
oaex @import "dos/oaex.mw"
oafs @import "oafs.mw"

app_bss @at ? @align 4 {
  @static disk: oafs::OafsDisk
}

main @at ? @align 4 {
  @fn entry() -> i32 {
    let p: *u32 = u32_to_ptr(*u32, memmap::bss::start);
    let end: *u32 = u32_to_ptr(*u32, memmap::bss::end);
    while p < end {
      *p = 0;
      p = p + 1;
    }

    let disk: *oafs::OafsDisk = &app_bss::disk;
    let root: oafs::OafsFile;
    let f: oafs::OafsFile;
    let info: oafs::OafsInfo;
    let dinfo: oafs::OafsDiskInfo;
    let seq: u32 = 0;

    if oafs::oafs_disk_open(disk, dos::USER_FS_SUPER_LBA) < 0 {
      return 1;
    }
    if oafs::oafs_file_open_root(disk, &root) < 0 {
      return 2;
    }
    if oafs::oafs_dir_open(&root, &f, "sat.txt", &info) < 0 {
      return 3;
    }

    // Superblock seeded at 0xFFFF_FFFE -> first touch hits 0xFFFF_FFFF
    if oafs::oafs_file_touch(&f) < 0 {
      return 4;
    }
    if oafs::oafs_file_get_write_seq(&f, &seq) < 0 || seq != 0xFFFF_FFFF {
      return 5;
    }
    if oafs::oafs_disk_get_info(disk, null, &dinfo) < 0 || dinfo.write_seq != 0xFFFF_FFFF {
      return 6;
    }

    // Further touch and write stay pinned at 0xFFFF_FFFF (no wrap)
    if oafs::oafs_file_touch(&f) < 0 {
      return 7;
    }
    let data: [u8; 4];
    data[0] = 'O';
    data[1] = 'K';
    data[2] = '!';
    data[3] = 0;
    if oafs::oafs_file_write(&f, &data[0], 3) != 3 {
      return 8;
    }
    if oafs::oafs_file_get_write_seq(&f, &seq) < 0 || seq != 0xFFFF_FFFF {
      return 9;
    }
    return 0;
  }
}

memmap @at dos::memmap::tpa::start..dos::memmap::tpa::end {
  app {
    @place main
    @place oafs::extra
    @place oafs::code
    @align 4
  }
  bss @align 4 {
    @place app_bss
    @align 4
  }
  stack @at ..dos::memmap::tpa::end {}
}

exe @at 0 {
  @inst oaex::exe_file(memmap::app, main::entry)
}
@output "oafs_sat_test.oex" exe
"""


class OafsWriteSeqTests(unittest.TestCase):
    def test_oafs_write_seq_leasing_amortization_and_move(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            oex = _compile_mw(_OAFS_WRITE_SEQ_TEST_MW, Path(tmp), "oafs_seq_test")
            disk = VirtualOafsDisk()
            sim = DosSim(disk)
            res = sim.run_oex(oex, ["/oafs_seq_test.oex"])
            self.assertEqual(res.exit_code, 0, f"failed at step {res.exit_code}: {res.stdout}")
            self.assertEqual(disk.get_super_write_seq(), 192)
            self.assertEqual(disk.get_write_seq("/sub/moved.txt"), 8)
            self.assertEqual(disk.get_write_seq("/f2.txt"), 129)

    def test_oafs_write_seq_saturation_at_u32_max(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            oex = _compile_mw(_OAFS_SATURATION_TEST_MW, Path(tmp), "oafs_sat_test")
            disk = VirtualOafsDisk()
            disk.format_user_volume(files={"/sat.txt": b"init"})
            # Manually patch superblock write_seq to 0xFFFF_FFFE
            sb = bytearray(disk.read_sector(USER_FS_SUPER_LBA))
            struct.pack_into("<I", sb, 0x3C, 0xFFFF_FFFE)
            disk.write_sector(USER_FS_SUPER_LBA, sb)

            sim = DosSim(disk)
            res = sim.run_oex(oex, ["/oafs_sat_test.oex"])
            self.assertEqual(res.exit_code, 0, f"failed at step {res.exit_code}: {res.stdout}")
            self.assertEqual(disk.get_super_write_seq(), 0xFFFF_FFFF)
            self.assertEqual(disk.get_write_seq("/sat.txt"), 0xFFFF_FFFF)
            self.assertEqual(disk.read_file("/sat.txt"), b"OK!t")

    def test_touch_tool_advances_write_seq_and_preserves_contents(self) -> None:
        touch_oex = _compile_tool_if_needed(
            "o32/dos/tools/touch/main.mw",
            "o32/build/dos/tools/touch/touch.oex",
        )
        disk = VirtualOafsDisk()
        disk.format_user_volume(files={"/existing.txt": b"keep me"})
        self.assertEqual(disk.get_super_write_seq(), 1)
        self.assertEqual(disk.get_write_seq("/existing.txt"), 1)

        sim = DosSim(disk, host_bins={"touch": touch_oex})

        # 1. `touch /existing.txt` keeps content intact and bumps write_seq
        r1 = sim.run_command("touch /existing.txt")
        self.assertEqual(r1.exit_code, 0, r1.stdout)
        self.assertEqual(disk.read_file("/existing.txt"), b"keep me")
        seq1 = disk.get_write_seq("/existing.txt")
        assert seq1 is not None
        self.assertGreater(seq1, 1)

        # 2. Second `touch /existing.txt` bumps write_seq again across process boundary
        r2 = sim.run_command("touch /existing.txt")
        self.assertEqual(r2.exit_code, 0, r2.stdout)
        seq2 = disk.get_write_seq("/existing.txt")
        assert seq2 is not None
        self.assertGreater(seq2, seq1)
        self.assertEqual(disk.read_file("/existing.txt"), b"keep me")

        # 3. `touch /new.txt` creates empty file with write_seq > seq2
        r3 = sim.run_command("touch /new.txt")
        self.assertEqual(r3.exit_code, 0, r3.stdout)
        self.assertEqual(disk.read_file("/new.txt"), b"")
        seq3 = disk.get_write_seq("/new.txt")
        assert seq3 is not None
        self.assertGreater(seq3, seq2)

    def test_dos_obt_install_volume_has_zero_write_seq(self) -> None:
        dos_obt = REPO_ROOT / "o32" / "build" / "dos" / "dos.obt"
        if not dos_obt.is_file():
            self.skipTest("o32/build/dos/dos.obt not built yet")
        disk = VirtualOafsDisk()
        disk.load_install_bundle(dos_obt)
        self.assertEqual(disk.get_super_write_seq(INSTALL_FS_SUPER_LBA), 0)
        self.assertEqual(disk.get_write_seq("/dos/bin/cat.oex"), 0)


if __name__ == "__main__":
    unittest.main()
