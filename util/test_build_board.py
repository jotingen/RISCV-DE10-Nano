import contextlib
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import build_board as board
import make_linux_sd_payload as payload

REAL_FINGERPRINT = board.input_fingerprint


CORE = "core_pll|altera_pll_i|counter|divclk"
TOP_SOURCE = b'localparam CORE_CLK_FREQ = "65.0 MHz";\r\n'


def table(title, *rows):
    return "\n".join([f"; {title} ;", "+---+", "; header ;", "+---+",
                      *(f"; {row} ;" for row in rows), "+---+", ""])


def report(mhz, *, setup=0.1, hold=0.1, other_setup=0.1):
    return (table("Clocks", f"{CORE} ; Generated ; {1000 / mhz:.3f} ; {mhz}.0 MHz")
            + table("Slow Model Setup Summary", f"{CORE} ; {setup} ; 0", f"FPGA_CLK2_50 ; {other_setup} ; 0")
            + table("Slow Model Hold Summary", f"{CORE} ; {hold} ; 0"))


class BoardTestCase(unittest.TestCase):
    def setUp(self):
        workspace = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.top = workspace / "top.sv"
        self.top.write_bytes(TOP_SOURCE)
        self.timing = workspace / "board.sta.rpt"
        self.sof = workspace / "board.sof"
        self.sof.write_bytes(b"sof")
        self.inputs = "inputs-1"
        self.enterContext(patch.multiple(board, TOP=self.top, STA_REPORT=self.timing, SOF=self.sof,
                                         BUILD_STAMP=workspace / "stamp.json",
                                         input_fingerprint=lambda: self.inputs))
        self.output = self.enterContext(contextlib.redirect_stdout(io.StringIO()))


class BuildBoardTimingTests(BoardTestCase):
    def test_recompiles_with_margin_and_restores_source(self):
        calls = []

        def compile_board(*targets):
            calls.append((targets, self.top.read_bytes()))
            if len(calls) == 1:
                self.timing.write_text(report(65, setup=-1.25), encoding="ascii")
                os.utime(self.timing, (1_800_000_000, 1_800_000_000))
            else:
                self.timing.write_text(report(57), encoding="ascii")

        with patch.object(board, "make", side_effect=compile_board):
            board.build_with_timing(skip_compile=False, ignore_timing=False)
        self.assertEqual(calls, [(("fpga", "BOOT_ROM=spl"), TOP_SOURCE),
                                 (("fpga", "BOOT_ROM=spl"), TOP_SOURCE.replace(b"65.0", b"57.0"))])
        self.assertEqual(self.top.read_bytes(), TOP_SOURCE)
        self.assertIn("Estimated core clock limit: 60.11 MHz", self.output.getvalue())
        self.assertIn("Fitted core PLL: 57 MHz", self.output.getvalue())

    def test_wont_retry_other_clock_or_hold_failures(self):
        for violations in ({"other_setup": -0.1}, {"hold": -0.1}):
            with self.subTest(violations=violations):
                self.timing.unlink(missing_ok=True)
                with patch.object(board, "make", side_effect=lambda *_: self.timing.write_text(
                    report(65, setup=-1.25, **violations), encoding="ascii")) as make:
                    with self.assertRaisesRegex(SystemExit, "outside core setup"):
                        board.build_with_timing(skip_compile=False, ignore_timing=False)
                    make.assert_called_once()

    def test_stops_below_minimum(self):
        with patch.object(board, "make", side_effect=lambda *_: self.timing.write_text(
            report(65, setup=-5), encoding="ascii")) as make:
            with self.assertRaisesRegex(SystemExit, "below the 50 MHz minimum"):
                board.build_with_timing(skip_compile=False, ignore_timing=False)
            make.assert_called_once()

    def test_restores_source_if_retry_compile_fails(self):
        with patch.object(board, "make", side_effect=SystemExit("compile failed")):
            with self.assertRaisesRegex(SystemExit, "compile failed"):
                board.compile_fpga(57)
        self.assertEqual(self.top.read_bytes(), TOP_SOURCE)


class BuildBoardReuseTests(BoardTestCase):
    def build(self, **kwargs):
        with patch.object(board, "make", side_effect=self.fake_make) as make:
            board.build_with_timing(skip_compile=False, ignore_timing=False, **kwargs)
        return [call.args for call in make.call_args_list]

    def fake_make(self, *targets):
        self.builds = getattr(self, "builds", 0) + 1
        mtime = 1_800_000_000 + self.builds
        if targets[0] == "fpga":
            self.timing.write_text(report(65), encoding="ascii")
            os.utime(self.timing, (mtime, mtime))
        os.utime(self.sof, (mtime, mtime))

    def test_reuses_fit_until_inputs_change(self):
        compile_spl = [("fpga", "BOOT_ROM=spl")]
        self.assertEqual(self.build(), compile_spl)
        self.assertEqual(self.build(), [])
        self.assertIn("reusing it", self.output.getvalue())
        self.assertEqual(self.build(force_compile=True), compile_spl)
        self.inputs = "inputs-2"
        self.assertEqual(self.build(), compile_spl)

    def test_recompiles_after_an_outside_compile(self):
        self.build()
        self.fake_make("fpga", "BOOT_ROM=spl")
        self.assertEqual(self.build(), [("fpga", "BOOT_ROM=spl")])

    def test_restores_spl_rom_after_rom_swap(self):
        self.build()
        self.fake_make("fpga-swap-rom", "BOOT_ROM=bringup")
        self.assertEqual(self.build(), [("fpga-swap-rom", "BOOT_ROM=spl")])
        self.assertEqual(self.build(), [])

    def test_fingerprint_follows_qsf_files(self):
        project = Path(self.enterContext(tempfile.TemporaryDirectory()))
        source = project / "rtl.sv"
        source.write_text("module a; endmodule")
        (project / "ip").mkdir()
        (project / "DE10Nano.qsf").write_text('set_global_assignment -name SYSTEMVERILOG_FILE "rtl.sv"\n')
        with patch.multiple(board, ROOT=project, QUARTUS_DIR=project, SPL_ROM=project / "spl.mif"):
            first = REAL_FINGERPRINT()
            source.write_text("module b; endmodule")
            self.assertNotEqual(REAL_FINGERPRINT(), first)


class LinuxPayloadTests(unittest.TestCase):
    def test_badapple_variants_required_with_apps_and_copied_to_fat_root(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        out, apps, sd = (root / name for name in ("out", "apps", "sd"))
        out.mkdir()
        apps.mkdir()
        for name in payload.BOOT_FILES:
            (out / name).touch()
        for name in ("doom", "badapple", "badapple.webm"):
            (apps / name).write_bytes(name.encode("ascii"))

        variants = ("badapple-native15.mono", "badapple-native30.mono",
                    "badapple-2x15.mono", "badapple-2x30.mono")
        for name in variants[:-1]:
            (apps / name).write_bytes(name.encode("ascii"))
        with patch.multiple(payload, OUT=out, APP_DIR=apps), patch.object(payload, "write_linux_boot_script"):
            with self.assertRaisesRegex(FileNotFoundError, r"badapple-2x30\.mono"):
                payload.stage(sd, include_apps=True)
            (apps / variants[-1]).write_bytes(variants[-1].encode("ascii"))
            payload.stage(sd, include_apps=True)

        for name in variants:
            self.assertEqual((sd / name).read_bytes(), name.encode("ascii"))
        self.assertEqual((sd / "apps" / "badapple").read_bytes(), b"badapple")
        self.assertFalse(any(sd.rglob("*.webm")))


if __name__ == "__main__":
    unittest.main()
