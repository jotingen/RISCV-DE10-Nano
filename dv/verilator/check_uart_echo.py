"""Boot from the native SD card and check stdin -> UART RX -> echo firmware -> UART TX."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def main():
    root = Path(__file__).resolve().parents[2]
    exe = "soc_sim.exe" if os.name == "nt" else "soc_sim"
    binary = bytes([0, 0x55, 0xAA, 0xFF]) * 4
    data = b"UART echo\r\n" + binary

    def expect(image, expected, input_data=b"", profile=None):
        result = subprocess.run([
            root / "build" / "soc-sim" / exe,
            "--sd-image", image,
            # Direct payloads start at the DDR3 base, where SPL cannot place
            # its legacy header, so boot them with the small test loader.
            "+boot=build/sw/bootloader/bootloader_sd.bin",
            "--cycles", "2000000",
            *(["--profile", profile] if profile is not None else []),
        ], cwd=root, input=input_data, capture_output=True, check=True, timeout=180)
        if result.stdout != expected:
            raise SystemExit(f"Incorrect UART output: {result.stdout!r}; stderr: {result.stderr!r}")

    echo = root / "build" / "sw" / "tests" / "ddr3" / "10_uart_echo"
    with tempfile.TemporaryDirectory() as directory:
        profile = Path(directory) / "profile.json"
        logged = data + b'"\\\n\npartial'
        expect(echo.with_suffix(".img"), b"> " + logged, logged, profile)
        report = json.loads(profile.read_text(encoding="utf-8"))
        sections = report["sections"]
        text = ["> UART echo", (binary + b'"\\').decode("latin-1"), ""]
        if [(s["trigger"], s["text"]) for s in sections] != [("newline", line) for line in text]:
            raise SystemExit(f"Incorrect UART profile sections: {sections!r}")
        end = 0
        for section in sections:
            if (section["start_cycle"] != end
                    or section["end_cycle"] - end != section["cycles"]
                    or sum(section["hist"]["ready_hist"]) != section["cycles"]):
                raise SystemExit(f"Incorrect UART profile section counters: {section!r}")
            end = section["end_cycle"]
        if end >= report["cycles"]:
            raise SystemExit("Expected unsectioned cycles after the final newline")

        program = Path(directory) / "multi_sector.bin"
        image = program.with_suffix(".img")
        program.write_bytes(echo.with_suffix(".bin").read_bytes() + b"\xa5" * 512)
        subprocess.run([sys.executable, root / "util" / "make_sd_boot_image.py", program, image],
                       check=True)
        expect(image, b"> " + data, data)
        with image.open("r+b") as card:
            card.seek(0x101 * 512)
            card.write(b"\x5a")
        expect(image, b"SD boot: payload CRC mismatch\r\n")
    print("UART echo passed")


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "util"))
    from tool_env import setup_tool_path
    setup_tool_path()
    main()
