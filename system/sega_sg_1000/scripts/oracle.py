"""Run one cartridge in the RTL simulator and in MAME with the same joypad
script, and compare screen, VRAM and work RAM at checkpoint frames."""
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

SYSTEM = Path(__file__).resolve().parents[1]
SIMULATOR = SYSTEM / "work/obj/Vsega_sg_1000"
W, H = 256, 192
# MAME's frame notifier counts one frame more than the RTL at the same machine
# time (both run the diagnostic cartridge's frame counter).
MAME_OFFSET = -1


def find_mame():
    path = os.environ.get("MAME") or shutil.which("mame") or "/usr/games/mame"
    if not Path(path).exists():
        raise SystemExit("MAME not found: install it or set MAME=<path>")
    return path


class Rtl:
    def __init__(self, cart):
        self.process = subprocess.Popen([str(SIMULATOR)], stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, text=True)
        self.command(f"CART {cart}")

    def command(self, line):
        self.process.stdin.write(line + "\n")
        self.process.stdin.flush()
        reply = json.loads(self.process.stdout.readline())
        if "error" in reply:
            raise RuntimeError(reply["error"])
        return reply

    def close(self):
        self.process.stdin.write("QUIT\n")
        self.process.stdin.flush()
        self.process.wait(timeout=10)


def run_rtl(cart, checks, pads):
    """pads: {frame: mask}; the mask applies from that frame onwards."""
    sim = Rtl(cart)
    dumps, frame = {}, 0
    for stop in sorted(set(checks) | set(pads)):
        if stop > frame:
            state = sim.command(f"FRAMES {stop - frame}")
            frame = stop
            if state["fault"]:
                raise AssertionError(f"CPU fault by frame {stop}")
        if stop in pads:
            sim.command(f"PAD {pads[stop] & 63} 0")
            sim.command(f"PAUSE {pads[stop] >> 6 & 1}")
        if stop in checks:
            screen = bytes.fromhex(sim.command("SCREEN")["screen"])
            memory = sim.command("MEM")
            dumps[stop] = (screen, bytes.fromhex(memory["vram"]),
                           bytes.fromhex(memory["ram"]))
    sim.close()
    return dumps


def run_mame(cart, checks, pads, wav=None):
    """wav: path for MAME's audio output."""
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(os.environ, ORACLE_OUT=tmp + "/",
                   ORACLE_CHECKS=",".join(str(f + MAME_OFFSET) for f in checks),
                   ORACLE_PADS=",".join(f"{f + MAME_OFFSET}:{m}" for f, m in pads.items()),
                   SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
        subprocess.run(
            [find_mame(), "sg1000", "-cart", str(Path(cart).resolve()),
             *(["-wavwrite", str(Path(wav).resolve())] if wav else []),
             "-video", "none", "-sound", "none", "-nothrottle", "-skip_gameinfo",
             "-noreadconfig", "-seconds_to_run", str(max(checks) // 50 + 10),
             "-autoboot_delay", "0", "-autoboot_script",
             str(SYSTEM / "scripts/mame_oracle.lua")],
            cwd=tmp, env=env, check=True, timeout=600,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        dumps = {}
        for frame in checks:
            base = Path(tmp) / str(frame + MAME_OFFSET)
            width, height = map(int, Path(f"{base}.size").read_text().split())
            argb = Path(f"{base}.argb").read_bytes()
            dumps[frame] = ((width, height, argb),
                            Path(f"{base}.vram").read_bytes(),
                            Path(f"{base}.ram").read_bytes())
        return dumps


def screen_mismatches(indices, mame_screen):
    """Count pixels where the RTL palette index and MAME's RGB value are not a
    one-to-one mapping (indices 0 and 1 are both black)."""
    width, height, argb = mame_screen
    left, top = (width - W) // 2, (height - H) // 2
    pairs = {}
    for y in range(H):
        for x in range(W):
            offset = ((y + top) * width + x + left) * 4
            index = indices[y * W + x]
            key = (1 if index == 0 else index, argb[offset:offset + 3])
            pairs[key] = pairs.get(key, 0) + 1
    by_index, by_rgb, bad = {}, {}, 0
    for (index, rgb), count in sorted(pairs.items(), key=lambda kv: -kv[1]):
        if by_index.setdefault(index, rgb) != rgb or by_rgb.setdefault(rgb, index) != index:
            bad += count
    return bad


def compare(rtl, mame):
    """Return {frame: (screen pixels, VRAM bytes, RAM bytes) that differ}."""
    result = {}
    for frame in rtl:
        screen, vram, ram = rtl[frame]
        m_screen, m_vram, m_ram = mame[frame]
        result[frame] = (screen_mismatches(screen, m_screen),
                         sum(a != b for a, b in zip(vram, m_vram)),
                         sum(a != b for a, b in zip(ram, m_ram)))
    return result
