"""Check native stdin -> UART RX -> DDR3 firmware -> UART TX -> stdout."""

import os
from pathlib import Path
import subprocess


def main():
    root = Path(__file__).resolve().parents[2]
    exe = "soc_sim.exe" if os.name == "nt" else "soc_sim"
    data = b"UART echo\r\n" + bytes([0, 0x55, 0xAA, 0xFF]) * 4
    result = subprocess.run([
        root / "build" / "soc-sim" / exe,
        "+boot=build/sw/bootloader/bootloader_preloaded.bin",
        "--ddr", "build/sw/tests/ddr3/10_uart_echo.bin",
        "--cycles", "300000",
    ], cwd=root, input=data, capture_output=True, check=True, timeout=30)
    if result.stdout != b"> " + data:
        raise SystemExit(f"Incorrect UART output: {result.stdout!r}; stderr: {result.stderr!r}")
    print("UART echo passed")


if __name__ == "__main__":
    main()
