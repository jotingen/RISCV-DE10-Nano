"""Boot from SPI SD and check stdin -> UART RX -> echo firmware -> UART TX."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile


def main():
    root = Path(__file__).resolve().parents[2]
    exe = "soc_sim.exe" if os.name == "nt" else "soc_sim"
    data = b"UART echo\r\n" + bytes([0, 0x55, 0xAA, 0xFF]) * 4

    def expect(image, expected, input_data=b""):
        result = subprocess.run([
            root / "build" / "soc-sim" / exe,
            "--sd-image", image,
            # Direct payloads start at the DDR3 base, where SPL cannot place
            # its legacy header, so boot them with the small test loader.
            "+boot=build/sw/bootloader/bootloader_sd.bin",
            "--cycles", "2000000",
        ], cwd=root, input=input_data, capture_output=True, check=True, timeout=30)
        if result.stdout != expected:
            raise SystemExit(f"Incorrect UART output: {result.stdout!r}; stderr: {result.stderr!r}")

    echo = root / "build" / "sw" / "tests" / "ddr3" / "10_uart_echo"
    expect(echo.with_suffix(".img"), b"> " + data, data)
    with tempfile.TemporaryDirectory() as directory:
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
    main()
