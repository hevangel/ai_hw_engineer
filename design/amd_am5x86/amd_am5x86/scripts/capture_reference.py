#!/usr/bin/env python3
"""Run a game disk in QEMU and keep every distinct mode 13h picture.

    capture_reference.py DISK.img OUTPUT_DIRECTORY [FRAMES]

QEMU is the independent processor model: its CPU and x87 emulation share no
code with this design. The instruction counter slows the guest so that each
picture is sampled several times. Pictures caught half drawn are kept too;
they only add unused references.
"""
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def main(disk, output, count=200):
    output = Path(output)
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        shutil.copy(disk, f"{scratch}/disk.img")
        qemu = subprocess.Popen([
            "qemu-system-i386", "-M", "isapc", "-cpu", "486", "-m", "16", "-display", "none",
            "-vga", "std", "-nic", "none", "-icount", "shift=5,sleep=off",
            "-drive", f"file={scratch}/disk.img,format=raw,if=none,id=disk",
            "-device", "ide-hd,drive=disk,cyls=615,heads=4,secs=17",
            "-monitor", f"unix:{scratch}/monitor,server,nowait"])
        try:
            while not Path(scratch, "monitor").exists():
                time.sleep(0.05)
            monitor = socket.socket(socket.AF_UNIX)
            monitor.connect(f"{scratch}/monitor")

            def command(text):
                monitor.sendall(text.encode() + b"\n")
                reply = b""
                while not reply.endswith(b"(qemu) "):
                    reply += monitor.recv(65536)
                return reply

            monitor.recv(65536)
            picture = Path(scratch, "picture.ppm")
            saved, last = 0, None
            while saved < count:
                command("stop")
                command(f"screendump {picture}")
                graphics = b"0x13" in command("xp /1bx 0x449")
                command("cont")
                data = picture.read_bytes()
                if graphics and data != last:
                    (output / f"{saved:05d}.ppm").write_bytes(data)
                    saved += 1
                last = data
                time.sleep(0.001 if graphics else 0.05)
        finally:
            qemu.kill()
            qemu.wait()
    print(f"{saved} reference pictures in {output}")


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4):
        raise SystemExit(__doc__)
    main(sys.argv[1], sys.argv[2], *map(int, sys.argv[3:]))
