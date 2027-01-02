"""Boot OpenSBI + Linux in the Verilator SoC and check the /init echo terminal.

Build the images first with util/build_linux.sh. The boot takes over an hour of
wall-clock time in the simulator; the script prints the UART output as it runs.
"""

import os
from pathlib import Path
import subprocess
import sys
import threading
import time


def main():
    root = Path(__file__).resolve().parents[2]
    exe = root / "build" / "soc-sim" / ("soc_sim.exe" if os.name == "nt" else "soc_sim")
    image = root / "build" / "linux" / "out" / "linux-ddr.bin"
    launcher = b"DE10-Nano Linux launcher\n"
    prompt = b"Commands: doom, badapple, memtest, help\n# "
    line, reply = b"hello linux\r", b"echo: hello linux\n# "
    help_line = b"help\r"
    help_reply = (b"doom (Freedoom IWAD on FAT), badapple [native15|native30|2x15|2x30],\n"
                  b"memtest (write/read back all free RAM), help\n# ")
    timeout = float(os.environ.get("LINUX_BOOT_TIMEOUT", 3 * 3600))

    sim = subprocess.Popen([
        exe, "+boot=build/sw/bootloader/bootloader_preloaded.bin",
        "--ddr", image, "--cycles", "4000000000",
    ], cwd=root, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    output = bytearray()
    lock = threading.Lock()

    def reader():
        while byte := sim.stdout.read(1):
            with lock:
                output.extend(byte)
            sys.stdout.buffer.write(byte)
            sys.stdout.flush()

    threading.Thread(target=reader, daemon=True).start()
    start = time.monotonic()

    def wait_for(text):
        while time.monotonic() - start < timeout:
            with lock:
                if text in output.replace(b"\r", b""):
                    return time.monotonic() - start
            if sim.poll() is not None:
                break
            time.sleep(1)
        sim.kill()
        raise SystemExit(f"\nTimed out or exited waiting for {text!r}")

    try:
        wait_for(launcher)
        booted = wait_for(prompt)
        sim.stdin.write(line)
        sim.stdin.flush()
        echoed = wait_for(reply)
        sim.stdin.write(help_line)
        sim.stdin.flush()
        wait_for(help_reply)
    finally:
        sim.kill()
    print(f"\nLinux echo terminal passed: prompt after {booted / 60:.1f} min, "
          f"echo after {(echoed - booted):.0f} s; launcher help passed")


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "util"))
    from tool_env import setup_tool_path
    setup_tool_path()
    main()
