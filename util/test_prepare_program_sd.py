import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import prepare_program_sd as prepare


class PrepareProgramSdTests(unittest.TestCase):
    def setUp(self):
        workspace = self.enterContext(tempfile.TemporaryDirectory())
        self.card = Path(workspace) / "card"
        self.card.mkdir()
        self.rbf = Path(workspace) / "bringup.rbf"
        self.rbf.write_bytes(b"diagnostic")
        self.output = self.enterContext(contextlib.redirect_stdout(io.StringIO()))
        self.enterContext(contextlib.redirect_stderr(self.output))
        self.enterContext(patch.object(prepare, "setup_tool_path"))
        self.enterContext(patch.object(prepare.shutil, "which", side_effect=lambda name: name))

    def test_bringup_dry_run_preserves_boot_files(self):
        script = self.card / prepare.HPS_SCRIPT_NAME
        script.write_bytes(b"stock boot")
        prepare.main(["--bringup", str(self.card), "--fpga-image", str(self.rbf), "--dry-run"])

        self.assertIn("Back up u-boot.scr", self.output.getvalue())
        self.assertIn("Generate and replace", self.output.getvalue())
        self.assertIn("Found mkimage", self.output.getvalue())
        self.assertEqual(list(self.card.iterdir()), [script])
        self.assertEqual(script.read_bytes(), b"stock boot")

    def payload_args(self):
        payload = self.card.with_name("payload")
        payload.mkdir()
        (payload / "boot.scr").write_bytes(b"RISC-V script")
        (payload / "assets").mkdir()
        (payload / "assets" / "game.dat").write_bytes(b"game data")
        uboot = self.card.with_name("custom-uboot.img")
        uboot.write_bytes(b"RISC-V U-Boot")
        return payload, ["--payload", str(payload), "--card", str(self.card),
                         "--fpga-image", str(self.rbf), "--uboot", str(uboot)]

    def test_payload_dry_run_and_install_preserve_layout_and_overwrite_policy(self):
        payload, args = self.payload_args()
        self.enterContext(patch.dict(prepare.ARM_SCRIPT, {
            prepare.HPS_SCRIPT_NAME: lambda path: path.write_bytes(b"ARM script"),
        }))
        prepare.main([*args, "--dry-run"])
        self.assertIn(str(self.card / "assets" / "game.dat"), self.output.getvalue())
        self.assertEqual(list(self.card.iterdir()), [])

        prepare.main(args)
        expected = {"assets/game.dat": b"game data", "boot.scr": b"RISC-V script",
                    "fpga.rbf": b"diagnostic", "u-boot.img": b"RISC-V U-Boot", "u-boot.scr": b"ARM script"}
        self.assertEqual({path.relative_to(self.card).as_posix(): path.read_bytes()
                          for path in self.card.rglob("*") if path.is_file()}, expected)
        with self.assertRaises(SystemExit):
            prepare.main(args)
        self.assertIn("use --overwrite", self.output.getvalue())
        (payload / "assets" / "game.dat").write_bytes(b"updated data")
        prepare.main([*args, "--overwrite"])
        self.assertEqual((self.card / "assets" / "game.dat").read_bytes(), b"updated data")

    def test_payload_rejects_reserved_names_and_destination_parent_conflicts_before_writing(self):
        payload, args = self.payload_args()
        conflict = payload / "U-BOOT.SCR"
        conflict.write_bytes(b"not the ARM script")
        with self.assertRaises(SystemExit):
            prepare.main(args)
        self.assertIn("conflicting FAT payload path", self.output.getvalue())
        self.assertEqual(list(self.card.iterdir()), [])

        conflict.unlink()
        blocked = self.card / "assets"
        blocked.write_bytes(b"existing file")
        with self.assertRaises(SystemExit):
            prepare.main([*args, "--overwrite"])
        self.assertIn("not a regular output directory", self.output.getvalue())
        self.assertEqual(list(self.card.iterdir()), [blocked])

    def test_c_drive_is_refused_before_any_disk_query(self):
        with patch.object(prepare.subprocess, "run") as run:
            for drive in ("C:", "c:\\", "C:/"):
                with self.subTest(drive=drive), self.assertRaises(SystemExit) as error:
                    prepare.main(["--bringup", drive, "--dry-run"])
                self.assertEqual(error.exception.code, 1)
        self.assertIn("C: is reserved", self.output.getvalue())
        run.assert_not_called()

    @unittest.skipUnless(os.name == "nt" and Path("C:\\").is_dir(), "Windows C: drive required")
    def test_c_drive_root_aliases_are_not_staging_directories(self):
        for drive in ("C:\\.", "\\\\?\\C:\\"):
            with self.subTest(drive=drive), self.assertRaises(SystemExit) as error:
                prepare.main(["--bringup", drive, "--dry-run"])
            self.assertEqual(error.exception.code, 1)
        self.assertIn("C: is reserved", self.output.getvalue())

    def test_bringup_defaults_to_d_but_recovery_requires_explicit_drive(self):
        with patch.object(prepare, "windows_card", side_effect=ValueError("Test stop")) as probe:
            with self.assertRaises(SystemExit) as error:
                prepare.main(["--bringup", "--dry-run"])
            self.assertEqual(error.exception.code, 1)
            probe.assert_called_once_with("D:")
            probe.reset_mock()
            with self.assertRaises(SystemExit) as error:
                prepare.main(["--bringup", "--reimage-from", "terasic.img"])
            self.assertEqual(error.exception.code, 2)
            probe.assert_not_called()

    def test_scsi_card_reader_must_report_removable_media(self):
        disk = {"FriendlyName": "Card reader", "BusType": "SCSI", "DriveType": "Removable",
                "IsBoot": False, "IsSystem": False, "LogicalSectorSize": 512}
        with patch.object(prepare.subprocess, "run") as run:
            run.return_value.stdout = json.dumps(disk)
            self.assertEqual(prepare.windows_card("D:"), disk)
            run.return_value.stdout = json.dumps({**disk, "DriveType": "Fixed"})
            with self.assertRaisesRegex(ValueError, "not a removable card"):
                prepare.windows_card("D:")

    def recovery_args(self, disk):
        self.enterContext(patch.object(prepare, "card_partitions", return_value={
            "Style": "GPT", "FileSystem": "exFAT",
            "Partitions": [{"DriveLetter": "E", "PartitionNumber": 1, "Offset": 1048576,
                            "Size": disk["Size"] - 1048576, "MbrType": None, "IsReadOnly": False}],
        }))
        self.enterContext(patch.object(prepare, "read_mbr", return_value=None))
        self.enterContext(patch.object(prepare, "running_as_admin", return_value=True))
        hps = self.rbf.with_suffix(".img")
        hps.write_bytes(b"HPS boot data")
        return ["--bringup", "E:", "--fpga-image", str(self.rbf), "--reimage-from", str(hps)]

    def test_recovery_preview_reports_physical_target_without_writing(self):
        disk = {"Number": 4, "FriendlyName": "Test SD", "BusType": "SD",
                "Size": 4 * 1024**3, "IsReadOnly": False}
        args = self.recovery_args(disk)
        with patch.object(prepare, "windows_card", return_value=disk), \
                patch.object(prepare.tempfile, "TemporaryDirectory") as staging, \
                patch.object(prepare.subprocess, "run") as run:
            prepare.main([*args, "--dry-run"])
        staging.assert_not_called()
        run.assert_not_called()
        self.assertIn("Windows sees GPT", self.output.getvalue())
        self.assertIn(r"\\.\PhysicalDrive4", self.output.getvalue())
        self.assertIn("erase all existing partitions", self.output.getvalue())

    def test_recovery_refuses_disk_that_changed_after_planning(self):
        disk = {"Number": 4, "FriendlyName": "Test SD", "BusType": "SD",
                "Size": 4 * 1024**3, "IsReadOnly": False, "UniqueId": "old"}
        args = self.recovery_args(disk)
        with patch.object(prepare, "windows_card", side_effect=[disk, {**disk, "UniqueId": "new"}]), \
                patch.object(prepare, "build_image"), \
                patch.object(prepare, "write_hps_boot_script"), patch.object(prepare.subprocess, "run") as run:
            with self.assertRaises(SystemExit) as error:
                prepare.main(args)
        self.assertEqual(error.exception.code, 1)
        self.assertIn("no longer resolves to the same disk", self.output.getvalue())
        run.assert_not_called()

    def test_incompatible_card_does_not_reimage_by_default(self):
        disk = {"Number": 4, "FriendlyName": "Test SD", "BusType": "SD",
                "Size": 4 * 1024**3, "IsReadOnly": False}
        args = self.recovery_args(disk)
        with patch.object(prepare, "windows_card", return_value=disk), \
                patch.object(prepare, "reimage_card") as reimage:
            with self.assertRaises(SystemExit) as error:
                prepare.main(args[:-2])
        self.assertEqual(error.exception.code, 1)
        self.assertIn("No files will be written", self.output.getvalue())
        reimage.assert_not_called()


if __name__ == "__main__":
    unittest.main()
