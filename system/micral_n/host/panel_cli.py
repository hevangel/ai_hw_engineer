#!/usr/bin/env python3
"""Command-line interface (CLI) and REPL for the Micral N 8008 simulator."""

from __future__ import annotations

import argparse
import json
import sys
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


def render_status_text(state: dict[str, Any], use_color: bool = False) -> str:
    """Format a compact terminal snapshot of the Micral N console."""
    amber = "\033[33;1m" if use_color else ""
    green = "\033[32;1m" if use_color else ""
    red = "\033[31;1m" if use_color else ""
    dim = "\033[90m" if use_color else ""
    reset = "\033[0m" if use_color else ""

    halted = bool(state.get("halted"))
    running = bool(state.get("running"))
    mode = "STOP" if halted else ("AUTO" if running else "WAIT")
    mode_col = red if halted else (green if running else amber)

    pc = int(state.get("pc", 0))
    acc = int(state.get("a", 0))
    flags = int(state.get("flags", 0))
    addr = int(state.get("address", 0))
    data = int(state.get("data", 0))

    cycles_active = [
        label
        for key, label in (
            ("memoryRead", "READ"),
            ("memoryWrite", "WRITE"),
            ("ioRead", "I/O-IN"),
            ("ioWrite", "I/O-OUT"),
            ("halted", "STOP"),
        )
        if state.get(key)
    ]
    cycle_str = " ".join(cycles_active) if cycles_active else "IDLE"

    addr_lamps = format_bits(addr, 14, split_at=8)
    data_lamps = format_bits(data, 8, split_at=4)
    in5_val = int(state.get("panelInput", 0))
    sub_val = int(state.get("switchData", 0))
    sub_on = "ON" if state.get("substitution") else "OFF"
    trap_on = "ON" if state.get("trapEnabled") else "OFF"
    trap_addr = int(state.get("trapAddress", 0))

    mem_base = int(state.get("memoryBase", pc & 0x3FF0))
    mem_bytes = " ".join(f"{b:02X}" for b in state.get("memory", []))
    ram_bytes = " ".join(f"{b:02X}" for b in state.get("ram", []))
    tty_text = decode_tty(state.get("tty", ""))
    tty_tail = tty_text.splitlines()[-4:] if tty_text else []

    lines = [
        f"{amber}R2E MICRAL N{reset}  [{mode_col}{mode}{reset}]  "
        f"PC={pc:04X}  ACC={acc:02X}  FLAGS={format_flags(flags)}  "
        f"CYC={state.get('cycles', 0)}  INS={state.get('instructions', 0)}",
        f"  ADDR S13..0 : [{addr_lamps}] {addr:04X}   DATA D7..0 : [{data_lamps}] {data:02X}   BUS: {cycle_str}",
        f"  SUB: {sub_on:<3} {sub_val:02X}  |  IN5: {in5_val:02X} [{format_bits(in5_val, 8, split_at=4)}]  |  "
        f"TRAP: {trap_on:<3} {trap_addr:04X}  |  LAST OUT P{state.get('lastOutputPort', 0):02d}={state.get('lastOutputData', 0):02X}",
        f"  {dim}MEM {mem_base:04X}:{reset} {mem_bytes}",
        f"  {dim}RAM 1000:{reset} {ram_bytes}",
    ]
    if tty_tail:
        lines.append(f"  {dim}TTY:{reset}")
        for tline in tty_tail:
            lines.append(f"    | {tline}")
    return "\n".join(lines)


def _emit(payload: dict[str, Any], as_json: bool) -> None:
    if as_json:
        print(json.dumps(payload, indent=2))
    else:
        print(render_status_text(payload, use_color=sys.stdout.isatty()))


def _print_repl_help() -> None:
    print(
        "Micral N REPL commands:\n"
        "  status                  Show CPU, lamps, memory, and TTY\n"
        "  auto | pause | reset    Start AUTO, pause (P/P), or INIT reset\n"
        "  step [n] | cycle [n]    Step N instructions or N clock cycles\n"
        "  run <n>                 Run a burst of N cycles (1..100000)\n"
        "  in <hex>                Set Input Group 5 byte (e.g. `in 80`)\n"
        "  sub on|off [hex]        Configure substitution switches\n"
        "  trap on|off [hex]       Configure address trap\n"
        "  poke <addr> <byte>      Write hex byte to memory\n"
        "  mem <addr> [len]        Inspect memory window (hex addr, dec len)\n"
        "  tty <text>              Send text + CR to ASR-33 and run 1200 cycles\n"
        "  boot                    Boot MIC-01 monitor (SUB 44, 30, 3B -> AUTO)\n"
        "  capture [cycles]        Record FST waveform capture\n"
        "  quit                    Exit REPL"
    )


def _cmd_repl(client: BaseMicralClient, args: argparse.Namespace) -> int:
    use_color = sys.stdout.isatty()
    print(render_status_text(client.state(advance_if_running=False), use_color=use_color))
    print("Type `help` for commands, `quit` to exit.")
    while True:
        try:
            raw = input("micral-n> ").strip()
        except (EOFError, KeyboardInterrupt):
            print()
            break
        if not raw:
            continue
        parts = raw.split()
        cmd = parts[0].lower()
        rest = parts[1:]
        try:
            if cmd in ("q", "quit", "exit"):
                break
            if cmd in ("h", "help", "?"):
                _print_repl_help()
            elif cmd in ("status", "s"):
                print(render_status_text(client.state(), use_color=use_color))
            elif cmd == "auto":
                print(render_status_text(client.auto(), use_color=use_color))
            elif cmd in ("pause", "pp"):
                print(render_status_text(client.pause(), use_color=use_color))
            elif cmd in ("reset", "init"):
                print(render_status_text(client.reset(), use_color=use_color))
            elif cmd == "step":
                count = int(rest[0]) if rest else 1
                print(render_status_text(client.step(count), use_color=use_color))
            elif cmd == "cycle":
                count = int(rest[0]) if rest else 1
                print(render_status_text(client.cycle(count), use_color=use_color))
            elif cmd == "run":
                cycles = int(rest[0]) if rest else 1200
                print(render_status_text(client.run_cycles(cycles), use_color=use_color))
            elif cmd in ("in", "input"):
                if not rest:
                    raise ValueError("usage: in <hex-byte>")
                print(render_status_text(client.set_input(parse_hex(rest[0], 0xFF)), use_color=use_color))
            elif cmd == "sub":
                if not rest or rest[0].lower() not in ("on", "off"):
                    raise ValueError("usage: sub on|off [hex-byte]")
                enabled = rest[0].lower() == "on"
                val = parse_hex(rest[1], 0xFF) if len(rest) > 1 else 0
                print(render_status_text(client.set_sub(enabled, val), use_color=use_color))
            elif cmd == "trap":
                if not rest or rest[0].lower() not in ("on", "off"):
                    raise ValueError("usage: trap on|off [hex-addr]")
                enabled = rest[0].lower() == "on"
                addr = parse_hex(rest[1], 0x3FFF) if len(rest) > 1 else 0
                print(render_status_text(client.set_trap(enabled, addr), use_color=use_color))
            elif cmd == "poke":
                if len(rest) < 2:
                    raise ValueError("usage: poke <hex-addr> <hex-byte>")
                st = client.poke(parse_hex(rest[0], 0x3FFF), parse_hex(rest[1], 0xFF))
                print(render_status_text(st, use_color=use_color))
            elif cmd == "mem":
                if not rest:
                    raise ValueError("usage: mem <hex-addr> [len]")
                addr = parse_hex(rest[0], 0x3FFF)
                length = int(rest[1]) if len(rest) > 1 else 16
                res = client.read_memory(addr, length)
                hex_bytes = " ".join(f"{b:02X}" for b in res["bytes"])
                print(f"{res['address']:04X}: {hex_bytes}")
            elif cmd == "tty":
                text = raw.split(None, 1)[1] if len(parts) > 1 else ""
                st = client.tty_send(text, cr=True, poll_cycles=1200)
                print(render_status_text(st, use_color=use_color))
            elif cmd in ("boot", "boot-monitor"):
                print(render_status_text(client.boot_monitor(), use_color=use_color))
            elif cmd == "capture":
                cycles = int(rest[0]) if rest else 512
                st = client.capture(cycles)
                print(
                    f"Captured #{st.get('captureVersion')} "
                    f"({st.get('captureCycles')} cycles from {st.get('captureStartCycle')})"
                )
            else:
                print(f"Unknown command {cmd!r}. Type `help`.", file=sys.stderr)
        except Exception as exc:
            print(f"Error: {exc}", file=sys.stderr)
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="panel_cli.py",
        description="CLI and TUI front end for the Micral N (Intel 8008) simulator.",
    )
    parser.add_argument("--url", default=DEFAULT_URL, help=f"HTTP panel URL (default: {DEFAULT_URL})")
    parser.add_argument("--simulator", help="Run directly against Vmicral_n binary instead of HTTP")
    parser.add_argument(
        "--image",
        default=str(_SYSTEM_DIR / "build/mo5_input_output.hex"),
        help="Hex image path for --simulator mode",
    )
    parser.add_argument("--fst", help="FST output path for --simulator mode")
    parser.add_argument("--timeout", type=float, default=15.0, help="HTTP timeout in seconds")
    parser.add_argument("--json", action="store_true", help="Emit JSON output")

    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("status", help="Show current machine state")
    sub.add_parser("auto", help="Enable AUTO run mode")
    sub.add_parser("pause", help="Pause machine (P/P)")
    sub.add_parser("reset", help="Pulse INIT reset")
    sub.add_parser("boot-monitor", help="Run manual II.3.1 boot sequence (SUB 44/30/3B -> AUTO)")
    sub.add_parser("repl", help="Interactive command REPL")
    sub.add_parser("tui", help="Full-screen interactive TUI")

    p_step = sub.add_parser("step", help="Step instructions")
    p_step.add_argument("-n", "--count", type=int, default=1, help="Instructions to step")

    p_cycle = sub.add_parser("cycle", help="Step clock cycles")
    p_cycle.add_argument("-n", "--count", type=int, default=1, help="Cycles to step")

    p_run = sub.add_parser("run", help="Execute a burst of cycles")
    p_run.add_argument("cycles", type=int, nargs="?", default=1200, help="Cycle count (1..100000)")

    p_in = sub.add_parser("input", help="Set Input Group 5 byte (hex)")
    p_in.add_argument("value", help="Hex byte 00..FF")

    p_sub = sub.add_parser("sub", help="Configure substitution switches")
    p_sub.add_argument("mode", choices=["on", "off"], help="Enable or disable substitution")
    p_sub.add_argument("value", nargs="?", default="00", help="Hex byte 00..FF")

    p_trap = sub.add_parser("trap", help="Configure address trap")
    p_trap.add_argument("mode", choices=["on", "off"], help="Enable or disable trap")
    p_trap.add_argument("address", nargs="?", default="0000", help="Hex address 0000..3FFF")

    p_poke = sub.add_parser("poke", help="Write byte to memory")
    p_poke.add_argument("address", help="Hex address 0000..3FFF")
    p_poke.add_argument("value", help="Hex byte 00..FF")

    p_mem = sub.add_parser("mem", help="Inspect memory bytes")
    p_mem.add_argument("address", help="Hex start address 0000..3FFF")
    p_mem.add_argument("length", type=int, nargs="?", default=16, help="Byte count 1..256")

    p_tty = sub.add_parser("tty", help="Send text to ASR-33 teletype")
    p_tty.add_argument("text", help="Text to send")
    p_tty.add_argument("--cr", action="store_true", help="Append carriage return (0x0D)")
    p_tty.add_argument("--wait-cycles", type=int, default=0, help="Run N cycles after sending")

    p_cap = sub.add_parser("capture", help="Capture RTL waveform to FST")
    p_cap.add_argument("cycles", type=int, nargs="?", default=512, help="Cycles to record (1..65536)")

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.command == "tui" and not args.simulator:
        from panel_tui import run_tui

        return run_tui(args.url, timeout=args.timeout)

    client: BaseMicralClient
    if args.simulator:
        client = DirectMicralClient(args.simulator, args.image, fst_path=args.fst)
    else:
        client = MicralClient(args.url, timeout=args.timeout)

    try:
        cmd = args.command
        if cmd == "tui":
            from panel_tui import run_tui_with_client

            return run_tui_with_client(client)
        if cmd == "repl":
            return _cmd_repl(client, args)
        if cmd == "status":
            _emit(client.state(), args.json)
        elif cmd == "auto":
            _emit(client.auto(), args.json)
        elif cmd == "pause":
            _emit(client.pause(), args.json)
        elif cmd == "reset":
            _emit(client.reset(), args.json)
        elif cmd == "boot-monitor":
            _emit(client.boot_monitor(), args.json)
        elif cmd == "step":
            _emit(client.step(args.count), args.json)
        elif cmd == "cycle":
            _emit(client.cycle(args.count), args.json)
        elif cmd == "run":
            _emit(client.run_cycles(args.cycles), args.json)
        elif cmd == "input":
            _emit(client.set_input(parse_hex(args.value, 0xFF)), args.json)
        elif cmd == "sub":
            _emit(client.set_sub(args.mode == "on", parse_hex(args.value, 0xFF)), args.json)
        elif cmd == "trap":
            _emit(client.set_trap(args.mode == "on", parse_hex(args.address, 0x3FFF)), args.json)
        elif cmd == "poke":
            _emit(client.poke(parse_hex(args.address, 0x3FFF), parse_hex(args.value, 0xFF)), args.json)
        elif cmd == "mem":
            res = client.read_memory(parse_hex(args.address, 0x3FFF), args.length)
            if args.json:
                print(json.dumps(res, indent=2))
            else:
                hex_bytes = " ".join(f"{b:02X}" for b in res["bytes"])
                print(f"{res['address']:04X}: {hex_bytes}")
        elif cmd == "tty":
            _emit(client.tty_send(args.text, cr=args.cr, poll_cycles=args.wait_cycles), args.json)
        elif cmd == "capture":
            _emit(client.capture(args.cycles), args.json)
        return 0
    except Exception as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    finally:
        client.close()


if __name__ == "__main__":
    raise SystemExit(main())
