"""Check the full SD -> U-Boot -> FAT boot script -> UART echo chain."""

import os
from pathlib import Path
import subprocess
import sys
import threading


def main():
    root = Path(__file__).resolve().parents[2]
    exe = "soc_sim.exe" if os.name == "nt" else "soc_sim"
    image = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "build" / "sw" / "uart-echo-uboot.img"
    output = bytearray()
    message = b"U-Boot UART echo\r\n"
    done = threading.Event()
    with subprocess.Popen([
        root / "build" / "soc-sim" / exe, "--sd-image", image,
    ], cwd=root, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as sim:
        def exchange():
            sent = False
            while byte := sim.stdout.read(1):
                output.extend(byte)
                if not sent and output.endswith(b"\r\n> "):
                    sim.stdin.write(message)
                    sim.stdin.flush()
                    sent = True
                if sent and output.endswith(message):
                    break
                if not sent and output.endswith(b"DE10> "):
                    break
            done.set()

        worker = threading.Thread(target=exchange)
        worker.start()
        done.wait(2400)
        if sim.poll() is None:
            sim.terminate()
        worker.join()

    if b"U-Boot 2025.10" not in output or not output.endswith(b"\r\n> " + message):
        raise SystemExit(f"U-Boot did not load and run the echo program: {bytes(output)!r}")
    print("U-Boot SD boot and UART echo passed")


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "util"))
    from tool_env import setup_tool_path
    setup_tool_path()
    main()
