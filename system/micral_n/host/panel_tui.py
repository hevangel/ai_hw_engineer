#!/usr/bin/env python3
"""Interactive full-screen TUI for the Micral N (Intel 8008) simulator."""

from __future__ import annotations

import argparse
import os
import queue
import sys
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

_HOST_DIR = Path(__file__).resolve().parent
_SYSTEM_DIR = _HOST_DIR.parent
if str(_HOST_DIR) not in sys.path:
    sys.path.insert(0, str(_HOST_DIR))

from panel_client import (  # noqa: E402
    DEFAULT_URL,
    BaseMicralClient,
    DirectMicralClient,
    MicralClient,
    decode_tty,
    format_bits,
    format_flags,
    parse_hex,
)


@dataclass
class TuiState:
    """Mutable UI state shared between renderer and input handler."""

    connected: bool = False
    error: str = ""
    show_help: bool = False
    tty_mode: bool = False
    command_mode: bool = False
    command_buf: str = ""
    status_msg: str = "Keys: a=AUTO p=P/P s=STEP c=CYCLE R=INIT 0-7=IN5 S=SUB T=TRAP t=TTY :=Cmd ?=Help Q=Quit"


def render_lines(
    sim_state: dict[str, Any] | None,
    ui: TuiState,
    width: int = 80,
    height: int = 24,
) -> list[tuple[str, str]]:
    """Build styled (text, style_tag) lines for the terminal screen."""
    w = max(60, width)
    lines: list[tuple[str, str]] = []
    st = sim_state or {}

    if sim_state and ui.connected:
        halted = bool(st.get("halted"))
        running = bool(st.get("running"))
        mode = "STOP" if halted else ("AUTO" if running else "WAIT")
        pc = int(st.get("pc", 0))
        acc = int(st.get("a", 0))
        flags = format_flags(int(st.get("flags", 0)))
        header = (
            f" R2E MICRAL N [{mode}]  PC:{pc:04X}  ACC:{acc:02X}  "
            f"F:{flags}  CYC:{st.get('cycles', 0)}  INS:{st.get('instructions', 0)}"
        )
    else:
        err = f" ({ui.error})" if ui.error else ""
        header = f" R2E MICRAL N [OFFLINE{err}]"
    lines.append((header[:w].ljust(w), "header"))

    addr = int(st.get("address", 0))
    data = int(st.get("data", 0))
    addr_lamps = format_bits(addr, 14, split_at=8)
    data_lamps = format_bits(data, 8, split_at=4)
    cycles = " ".join(
        label
        for key, label in (
            ("memoryRead", "READ"),
            ("memoryWrite", "WR"),
            ("ioRead", "IO-IN"),
            ("ioWrite", "IO-OUT"),
            ("halted", "STOP"),
        )
        if st.get(key)
    ) or "IDLE"
    lines.append((f" ADDR [{addr_lamps}] {addr:04X}   DATA [{data_lamps}] {data:02X}   [{cycles}]"[:w], "accent"))

    sub_on = "ON " if st.get("substitution") else "OFF"
    sub_val = int(st.get("switchData", 0))
    in5 = int(st.get("panelInput", 0))
    trap_on = "ON " if st.get("trapEnabled") else "OFF"
    trap_addr = int(st.get("trapAddress", 0))
    out_p = int(st.get("lastOutputPort", 0))
    out_d = int(st.get("lastOutputData", 0))
    lines.append(
        (
            f" SUB:{sub_on} {sub_val:02X}  |  IN5:{in5:02X} [{format_bits(in5, 8, split_at=4)}]  |  "
            f"TRAP:{trap_on} {trap_addr:04X}  |  OUT P{out_p:02d}={out_d:02X}"[:w],
            "ok" if st.get("running") else "normal",
        )
    )
    lines.append((" " + "-" * (w - 2), "dim"))

    mem_base = int(st.get("memoryBase", int(st.get("pc", 0)) & 0x3FF0))
    mem = st.get("memory", [])
    ram = st.get("ram", [])
    mem_hi = " ".join(f"{b:02X}" for b in mem[:8])
    mem_lo = " ".join(f"{b:02X}" for b in mem[8:16])
    ram_hi = " ".join(f"{b:02X}" for b in ram[:8])
    ram_lo = " ".join(f"{b:02X}" for b in ram[8:16])
    outs = st.get("outputs", [])
    out_row1 = " ".join(f"{b:02X}" for b in outs[:8])
    out_row2 = " ".join(f"{b:02X}" for b in outs[8:16])
    out_row3 = " ".join(f"{b:02X}" for b in outs[16:24])

    left_pane = [
        (f"MEM @ {mem_base:04X}-{((mem_base + 15) & 0x3FFF):04X}", "accent"),
        (f"  {mem_hi}", "normal"),
        (f"  {mem_lo}", "normal"),
        ("RAM @ 1000-100F", "accent"),
        (f"  {ram_hi}", "normal"),
        (f"  {ram_lo}", "normal"),
        ("OUTPUT LATCHES P08..31", "accent"),
        (f"  08: {out_row1}", "dim"),
        (f"  16: {out_row2}", "dim"),
        (f"  24: {out_row3}", "dim"),
    ]

    tty_text = decode_tty(st.get("tty", ""))
    tty_rows = tty_text.splitlines() if tty_text else ["(no teletype output yet)"]
    reserved = 6 + (2 if ui.show_help else 0)
    body_rows = max(6, min(len(left_pane), height - reserved))
    visible_tty = tty_rows[-body_rows:]
    tty_pad = [""] * max(0, body_rows - len(visible_tty)) + visible_tty

    if w >= 78:
        left_w = 34
        right_w = w - left_w - 4
        lines.append((f" {'MEMORY & PORTS':<{left_w}} | {'ASR-33 TELETYPE (11100/SC)':<{right_w}}"[:w], "dim"))
        for idx in range(body_rows):
            ltxt, ltag = left_pane[idx] if idx < len(left_pane) else ("", "normal")
            rtxt = tty_pad[idx] if idx < len(tty_pad) else ""
            row = f" {ltxt:<{left_w}} | {rtxt[:right_w]}"
            lines.append((row[:w], ltag if ltag != "normal" else "normal"))
    else:
        for ltxt, ltag in left_pane[:6]:
            lines.append((f" {ltxt}"[:w], ltag))
        lines.append((" ASR-33 TELETYPE:", "accent"))
        for rtxt in visible_tty[-4:]:
            lines.append((f"   {rtxt}"[:w], "normal"))

    if ui.show_help:
        lines.append((" Help: a=AUTO p=Pause s=Step c=Cycle R=Reset 0..7=Toggle IN5 bit S=SUB T=TRAP", "accent"))
        lines.append(("       t=TTY input mode (Esc exits)  :=Command (`boot`, `in 80`, `poke 1000 5a`)  Q=Quit", "accent"))

    if ui.command_mode:
        lines.append((f" :{ui.command_buf}_"[:w], "busy"))
    elif ui.tty_mode:
        lines.append((" [TTY INPUT MODE] Type characters to ASR-33 (Enter=CR, Esc=Exit TTY mode)"[:w], "busy"))
    else:
        lines.append((f" {ui.status_msg}"[:w], "dim"))
    return lines


class AsyncMicralWorker:
    """Background polling and action dispatch for the Micral N TUI."""

    def __init__(self, client: BaseMicralClient) -> None:
        self.client = client
        self.queue: queue.Queue[tuple[str, Any]] = queue.Queue()
        self.lock = threading.Lock()
        self.sim_state: dict[str, Any] | None = None
        self.connected = False
        self.error = ""
        self.stop_event = threading.Event()
        self._poll_thread = threading.Thread(target=self._poll_loop, daemon=True)
        self._action_thread = threading.Thread(target=self._action_loop, daemon=True)

    def start(self) -> None:
        self._poll_thread.start()
        self._action_thread.start()

    def stop(self) -> None:
        self.stop_event.set()
        self.queue.put(("stop", None))
        self.client.close()

    def enqueue(self, kind: str, payload: Any = None) -> None:
        self.queue.put((kind, payload))

    def snapshot(self) -> tuple[dict[str, Any] | None, bool, str]:
        with self.lock:
            return self.sim_state, self.connected, self.error

    def _update(self, st: dict[str, Any]) -> None:
        with self.lock:
            self.sim_state = st
            self.connected = True
            self.error = ""

    def _poll_loop(self) -> None:
        while not self.stop_event.is_set():
            try:
                st = self.client.state()
                self._update(st)
                time.sleep(0.12 if st.get("running") else 0.25)
            except Exception as exc:
                with self.lock:
                    self.connected = False
                    self.error = str(exc)
                time.sleep(0.35)

    def _action_loop(self) -> None:
        while not self.stop_event.is_set():
            kind, payload = self.queue.get()
            if kind == "stop":
                break
            try:
                if kind == "control":
                    action, kwargs = payload
                    self._update(self.client.control(action, **kwargs))
                elif kind == "tty":
                    self._update(self.client.tty_send(payload))
                elif kind == "boot":
                    self._update(self.client.boot_monitor())
            except Exception as exc:
                with self.lock:
                    self.error = str(exc)


def _run_colon_command(cmd: str, ui: TuiState, worker: AsyncMicralWorker) -> bool:
    parts = cmd.strip().split()
    if not parts:
        return True
    verb = parts[0].lower()
    rest = parts[1:]
    try:
        if verb in ("q", "quit", "exit"):
            return False
        if verb == "boot":
            worker.enqueue("boot")
            ui.status_msg = "Booting MIC-01 monitor (SUB 44 30 3B -> AUTO)..."
        elif verb in ("in", "input") and rest:
            val = parse_hex(rest[0], 0xFF)
            worker.enqueue("control", ("INPUT", {"value": val}))
            ui.status_msg = f"IN5 = {val:02X}"
        elif verb == "sub" and rest and rest[0].lower() in ("on", "off"):
            en = rest[0].lower() == "on"
            val = parse_hex(rest[1], 0xFF) if len(rest) > 1 else 0
            worker.enqueue("control", ("SUB", {"enabled": en, "value": val}))
            ui.status_msg = f"SUB {'ON' if en else 'OFF'} {val:02X}"
        elif verb == "trap" and rest and rest[0].lower() in ("on", "off"):
            en = rest[0].lower() == "on"
            addr = parse_hex(rest[1], 0x3FFF) if len(rest) > 1 else 0
            worker.enqueue("control", ("TRAP", {"enabled": en, "address": addr}))
            ui.status_msg = f"TRAP {'ON' if en else 'OFF'} {addr:04X}"
        elif verb == "poke" and len(rest) >= 2:
            addr = parse_hex(rest[0], 0x3FFF)
            val = parse_hex(rest[1], 0xFF)
            worker.enqueue("control", ("POKE", {"address": addr, "value": val}))
            ui.status_msg = f"POKE {addr:04X} <- {val:02X}"
        elif verb == "capture":
            cycles = int(rest[0]) if rest else 512
            worker.enqueue("control", ("CAPTURE", {"cycles": cycles}))
            ui.status_msg = f"Capturing {cycles} cycles to FST..."
        else:
            ui.status_msg = f"Unknown command: {cmd}"
    except Exception as exc:
        ui.status_msg = f"Error: {exc}"
    return True


def _handle_key(
    ch: str,
    ui: TuiState,
    worker: AsyncMicralWorker,
    sim_state: dict[str, Any] | None,
) -> bool:
    """Process one keystroke. Return False to quit."""
    if ui.command_mode:
        if ch in ("\r", "\n"):
            cmd = ui.command_buf
            ui.command_mode = False
            ui.command_buf = ""
            return _run_colon_command(cmd, ui, worker)
        if ch == "\x1b":
            ui.command_mode = False
            ui.command_buf = ""
            return True
        if ch in ("\x7f", "\b", "KEY_BACKSPACE"):
            ui.command_buf = ui.command_buf[:-1]
            return True
        if len(ch) == 1 and ch.isprintable():
            ui.command_buf += ch
        return True

    if ui.tty_mode:
        if ch == "\x1b":
            ui.tty_mode = False
            ui.status_msg = "Exited TTY mode."
            return True
        if ch in ("\r", "\n"):
            worker.enqueue("tty", "\r")
            return True
        if ch in ("\x7f", "\b", "KEY_BACKSPACE"):
            worker.enqueue("tty", "\x08")
            return True
        if len(ch) == 1 and ch.isprintable():
            worker.enqueue("tty", ch)
        return True

    if ch == "Q":
        return False
    if ch == ":":
        ui.command_mode = True
        ui.command_buf = ""
        return True
    if ch == "t":
        ui.tty_mode = True
        return True
    if ch == "?":
        ui.show_help = not ui.show_help
        return True
    if ch == "a":
        worker.enqueue("control", ("AUTO", {}))
        ui.status_msg = "AUTO mode enabled"
        return True
    if ch in ("p", " "):
        worker.enqueue("control", ("PAUSE", {}))
        ui.status_msg = "Paused (P/P)"
        return True
    if ch == "s":
        worker.enqueue("control", ("STEP", {}))
        ui.status_msg = "Stepped 1 instruction"
        return True
    if ch == "c":
        worker.enqueue("control", ("CYCLE", {}))
        ui.status_msg = "Stepped 1 clock cycle"
        return True
    if ch == "R":
        worker.enqueue("control", ("RESET", {}))
        ui.status_msg = "INIT reset pulsed"
        return True
    if ch == "w":
        worker.enqueue("control", ("CAPTURE", {"cycles": 512}))
        ui.status_msg = "Captured 512 cycles to FST"
        return True
    if ch in "01234567" and sim_state is not None:
        bit = int(ch)
        nxt = int(sim_state.get("panelInput", 0)) ^ (1 << bit)
        worker.enqueue("control", ("INPUT", {"value": nxt}))
        ui.status_msg = f"IN5 bit {bit} toggled -> {nxt:02X}"
        return True
    if ch == "S" and sim_state is not None:
        en = not bool(sim_state.get("substitution"))
        val = int(sim_state.get("switchData", 0))
        worker.enqueue("control", ("SUB", {"enabled": en, "value": val}))
        ui.status_msg = f"SUB {'ON' if en else 'OFF'}"
        return True
    if ch == "T" and sim_state is not None:
        en = not bool(sim_state.get("trapEnabled"))
        addr = int(sim_state.get("trapAddress", 0))
        worker.enqueue("control", ("TRAP", {"enabled": en, "address": addr}))
        ui.status_msg = f"TRAP {'ON' if en else 'OFF'} {addr:04X}"
        return True
    return True


def _run_curses(worker: AsyncMicralWorker, ui: TuiState) -> int:
    import curses

    def _loop(stdscr: Any) -> int:
        try:
            curses.curs_set(0)
        except curses.error:
            pass
        stdscr.nodelay(True)
        stdscr.timeout(60)
        attr_map = {
            "header": curses.A_REVERSE | curses.A_BOLD,
            "busy": curses.A_BOLD,
            "ok": curses.A_BOLD,
            "accent": curses.A_BOLD,
            "dim": curses.A_DIM,
            "normal": curses.A_NORMAL,
        }
        if curses.has_colors():
            curses.start_color()
            try:
                curses.use_default_colors()
                bg = -1
            except curses.error:
                bg = curses.COLOR_BLACK
            curses.init_pair(1, curses.COLOR_BLACK, curses.COLOR_YELLOW)
            curses.init_pair(2, curses.COLOR_YELLOW, bg)
            curses.init_pair(3, curses.COLOR_GREEN, bg)
            curses.init_pair(4, curses.COLOR_CYAN, bg)
            attr_map.update({
                "header": curses.color_pair(1) | curses.A_BOLD,
                "busy": curses.color_pair(2) | curses.A_BOLD,
                "ok": curses.color_pair(3) | curses.A_BOLD,
                "accent": curses.color_pair(4),
            })

        while True:
            sim_state, connected, error = worker.snapshot()
            ui.connected = connected
            ui.error = error
            h, w = stdscr.getmaxyx()
            stdscr.erase()
            for row_idx, (text, tag) in enumerate(render_lines(sim_state, ui, w, h)):
                if row_idx >= h:
                    break
                try:
                    stdscr.addnstr(row_idx, 0, text, w - 1, attr_map.get(tag, curses.A_NORMAL))
                except curses.error:
                    pass
            stdscr.refresh()
            try:
                key = stdscr.get_wch()
            except curses.error:
                continue
            if key == curses.KEY_BACKSPACE:
                ch = "KEY_BACKSPACE"
            elif isinstance(key, int):
                continue
            else:
                ch = key
            if not _handle_key(ch, ui, worker, sim_state):
                break
        return 0

    return curses.wrapper(_loop)


def _enable_windows_vt_mode() -> None:
    try:
        import ctypes

        kernel32 = ctypes.windll.kernel32  # type: ignore[attr-defined]
        handle = kernel32.GetStdHandle(-11)
        mode = ctypes.c_uint32()
        if kernel32.GetConsoleMode(handle, ctypes.byref(mode)):
            kernel32.SetConsoleMode(handle, mode.value | 0x0004)
    except Exception:
        pass


def _run_ansi_windows(worker: AsyncMicralWorker, ui: TuiState) -> int:
    import msvcrt
    import shutil

    _enable_windows_vt_mode()
    ansi_map = {
        "header": "\033[1;30;43m",
        "busy": "\033[1;33m",
        "ok": "\033[1;32m",
        "accent": "\033[36m",
        "dim": "\033[90m",
        "normal": "\033[0m",
    }
    sys.stdout.write("\033[?25l\033[2J")
    sys.stdout.flush()
    try:
        while True:
            sim_state, connected, error = worker.snapshot()
            ui.connected = connected
            ui.error = error
            size = shutil.get_terminal_size((80, 24))
            lines = render_lines(sim_state, ui, size.columns, size.lines)
            out = ["\033[H"]
            for text, tag in lines[: size.lines]:
                out.append(f"{ansi_map.get(tag, '')}{text}\033[0m\033[K\n")
            sys.stdout.write("".join(out))
            sys.stdout.flush()
            if msvcrt.kbhit():
                ch = msvcrt.getwch()
                if ch in ("\x00", "\xe0") and msvcrt.kbhit():
                    msvcrt.getwch()
                    ch = ""
                if ch and not _handle_key(ch, ui, worker, sim_state):
                    break
            time.sleep(0.05)
    finally:
        sys.stdout.write("\033[?25h\033[0m\n")
        sys.stdout.flush()
    return 0


def run_tui_with_client(client: BaseMicralClient) -> int:
    worker = AsyncMicralWorker(client)
    worker.start()
    ui = TuiState()
    try:
        if os.name == "nt":
            return _run_ansi_windows(worker, ui)
        return _run_curses(worker, ui)
    except KeyboardInterrupt:
        return 0
    finally:
        worker.stop()


def run_tui(url: str = DEFAULT_URL, timeout: float = 15.0) -> int:
    return run_tui_with_client(MicralClient(url, timeout=timeout))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="panel_tui.py",
        description="Full-screen TUI for the Micral N 8008 simulator.",
    )
    parser.add_argument("--url", default=DEFAULT_URL, help=f"HTTP panel URL (default: {DEFAULT_URL})")
    parser.add_argument("--simulator", help="Run directly against Vmicral_n binary instead of HTTP")
    parser.add_argument(
        "--image",
        default=str(_SYSTEM_DIR / "build/mo5_input_output.hex"),
        help="Hex image path for --simulator mode",
    )
    parser.add_argument("--timeout", type=float, default=15.0, help="HTTP timeout in seconds")
    args = parser.parse_args(argv)
    if args.simulator:
        return run_tui_with_client(DirectMicralClient(args.simulator, args.image))
    return run_tui(args.url, timeout=args.timeout)


if __name__ == "__main__":
    raise SystemExit(main())
