#!/usr/bin/env python3
"""Shared HTTP and direct-pipe client helpers for the Micral N simulator."""

from __future__ import annotations

import json
import os
import subprocess
import threading
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

DEFAULT_URL = os.environ.get("MICRAL_URL", "http://127.0.0.1:8080")


def parse_hex(text: str, max_val: int = 0x3FFF) -> int:
    """Parse a hexadecimal number (with optional 0x/$ prefix) within 0..max_val."""
    cleaned = text.strip().lower()
    if cleaned.startswith("$"):
        cleaned = cleaned[1:]
    elif cleaned.startswith("0x"):
        cleaned = cleaned[2:]
    if not cleaned:
        raise ValueError(f"Empty hexadecimal value: {text!r}")
    value = int(cleaned, 16)
    if not 0 <= value <= max_val:
        raise ValueError(f"Value {text!r} out of range 0..{max_val:X}")
    return value


def decode_tty(hex_str: str) -> str:
    """Convert hex-encoded TTY bytes into printable text (parity bit stripped)."""
    if not hex_str:
        return ""
    chars: list[str] = []
    for idx in range(0, len(hex_str) - 1, 2):
        byte = int(hex_str[idx : idx + 2], 16) & 0x7F
        if byte == 0x0D:
            chars.append("\n")
        elif byte == 0x0A:
            if not chars or chars[-1] != "\n":
                chars.append("\n")
        elif 0x20 <= byte < 0x7F:
            chars.append(chr(byte))
        else:
            chars.append(".")
    return "".join(chars)


def format_flags(flags: int) -> str:
    """Format 4-bit 8008 flags {C, Z, S, P} into a readable string."""
    names = ("C", "Z", "S", "P")
    return "".join(name if (flags & (1 << (3 - i))) else "." for i, name in enumerate(names))


def format_bits(value: int, width: int, split_at: int | None = None, on: str = "*", off: str = ".") -> str:
    """Render an integer as bit lamps from MSB down to LSB."""
    parts: list[str] = []
    for bit in range(width - 1, -1, -1):
        parts.append(on if (value & (1 << bit)) else off)
        if split_at is not None and bit == split_at:
            parts.append("|")
    return "".join(parts)


class BaseMicralClient:
    """Common control operations shared by HTTP and direct-pipe clients."""

    def state(self, advance_if_running: bool = True) -> dict[str, Any]:
        raise NotImplementedError

    def control(self, action: str, **kwargs: Any) -> dict[str, Any]:
        raise NotImplementedError

    def tty_send(self, text: str, cr: bool = False, poll_cycles: int = 0) -> dict[str, Any]:
        raise NotImplementedError

    def read_memory(self, address: int, length: int = 16) -> dict[str, Any]:
        raise NotImplementedError

    def health(self) -> dict[str, Any]:
        return {"ok": True}

    def close(self) -> None:
        return

    def auto(self) -> dict[str, Any]:
        return self.control("AUTO")

    def pause(self) -> dict[str, Any]:
        return self.control("PAUSE")

    def reset(self) -> dict[str, Any]:
        return self.control("RESET")

    def step(self, count: int = 1) -> dict[str, Any]:
        if count < 1:
            raise ValueError("step count must be >= 1")
        st: dict[str, Any] = {}
        for _ in range(count):
            st = self.control("STEP")
        return st

    def cycle(self, count: int = 1) -> dict[str, Any]:
        if count < 1:
            raise ValueError("cycle count must be >= 1")
        st: dict[str, Any] = {}
        for _ in range(count):
            st = self.control("CYCLE")
        return st

    def run_cycles(self, cycles: int = 1200) -> dict[str, Any]:
        if not 1 <= cycles <= 100000:
            raise ValueError("cycles must be 1..100000")
        return self.control("BURST", cycles=cycles)

    def set_input(self, value: int) -> dict[str, Any]:
        if not 0 <= value <= 255:
            raise ValueError("input value must be 0..255")
        return self.control("INPUT", value=value)

    def set_sub(self, enabled: bool, value: int = 0) -> dict[str, Any]:
        if not 0 <= value <= 255:
            raise ValueError("substitution value must be 0..255")
        return self.control("SUB", enabled=bool(enabled), value=value)

    def set_trap(self, enabled: bool, address: int = 0) -> dict[str, Any]:
        if not 0 <= address < 16384:
            raise ValueError("trap address must be 0..16383")
        return self.control("TRAP", enabled=bool(enabled), address=address)

    def poke(self, address: int, value: int) -> dict[str, Any]:
        if not 0 <= address < 16384 or not 0 <= value <= 255:
            raise ValueError("poke requires address 0..16383 and value 0..255")
        return self.control("POKE", address=address, value=value)

    def capture(self, cycles: int = 512) -> dict[str, Any]:
        if not 1 <= cycles <= 65536:
            raise ValueError("capture cycles must be 1..65536")
        return self.control("CAPTURE", cycles=cycles)

    def boot_monitor(self) -> dict[str, Any]:
        """Follow R2E Manual II.3.1: RESET, SUB 44/30/3B in CYCLE mode, AUTO, burst."""
        self.reset()
        for value in (0x44, 0x30, 0x3B):
            self.set_sub(True, value)
            self.cycle(1)
        self.set_sub(False, 0)
        self.auto()
        return self.run_cycles(2400)


class MicralClient(BaseMicralClient):
    """Loopback-enforced HTTP client for Micral N's host/server.py."""

    def __init__(self, url: str = DEFAULT_URL, timeout: float = 15.0) -> None:
        parsed = urllib.parse.urlsplit(url)
        if parsed.scheme != "http" or parsed.hostname not in ("localhost", "127.0.0.1", "::1"):
            raise ValueError(f"Micral URL must be loopback http: {url}")
        self.url = url.rstrip("/")
        self.timeout = timeout

    def _request(self, path: str, body: dict[str, Any] | None = None) -> dict[str, Any]:
        data = None if body is None else json.dumps(body).encode("utf-8")
        req = urllib.request.Request(
            self.url + path,
            data=data,
            headers={"Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=self.timeout) as response:
            raw = response.read().decode("utf-8", errors="replace")
            status = getattr(response, "status", 200)
        if not raw.strip():
            raise RuntimeError(f"Empty response from {self.url}{path} (HTTP {status})")
        result = json.loads(raw)
        if isinstance(result, dict) and result.get("error"):
            raise RuntimeError(str(result["error"]))
        return result

    def health(self) -> dict[str, Any]:
        return self._request("/api/health")

    def state(self, advance_if_running: bool = True) -> dict[str, Any]:
        return self._request("/api/state")

    def control(self, action: str, **kwargs: Any) -> dict[str, Any]:
        return self._request("/api/control", {"action": action, **kwargs})

    def tty_send(self, text: str, cr: bool = False, poll_cycles: int = 0) -> dict[str, Any]:
        payload = text + ("\r" if cr else "")
        st = self._request("/api/tty", {"text": payload})
        if poll_cycles > 0:
            st = self.run_cycles(poll_cycles)
        return st

    def read_memory(self, address: int, length: int = 16) -> dict[str, Any]:
        if not 0 <= address < 16384 or not 1 <= length <= 256:
            raise ValueError("memory query requires address 0..16383 and length 1..256")
        return self._request(f"/api/memory?addr={address}&len={length}")


class DirectMicralClient(BaseMicralClient):
    """Direct stdin/stdout pipe client spawning Vmicral_n without an HTTP server."""

    def __init__(
        self,
        simulator: str | Path,
        image: str | Path,
        fst_path: str | Path | None = None,
    ) -> None:
        sim_path = Path(simulator)
        img_path = Path(image)
        if not sim_path.is_file():
            raise FileNotFoundError(f"Simulator binary not found: {sim_path}")
        if not img_path.is_file():
            raise FileNotFoundError(f"Memory image not found: {img_path}")
        env = dict(os.environ)
        if fst_path is not None:
            env["MICRAL_FST_PATH"] = str(fst_path)
        self._lock = threading.Lock()
        self._last_state: dict[str, Any] | None = None
        self._process = subprocess.Popen(
            [str(sim_path), f"+image={img_path}"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
            bufsize=1,
            env=env,
        )

    def _command(self, line: str, update_state: bool = True) -> dict[str, Any]:
        with self._lock:
            if self._process.poll() is not None:
                raise RuntimeError("simulator exited")
            assert self._process.stdin is not None and self._process.stdout is not None
            self._process.stdin.write(line + "\n")
            self._process.stdin.flush()
            raw = self._process.stdout.readline()
            if not raw:
                raise RuntimeError("simulator returned no response")
            data = json.loads(raw)
            if update_state:
                self._last_state = data
            return data

    def health(self) -> dict[str, Any]:
        return {"ok": self._process.poll() is None, "surfer": False, "mode": "direct"}

    def state(self, advance_if_running: bool = True) -> dict[str, Any]:
        if advance_if_running and self._last_state and self._last_state.get("running"):
            return self._command("RUN 1200")
        return self._command("STATE")

    def control(self, action: str, **kwargs: Any) -> dict[str, Any]:
        if action in {"AUTO", "PAUSE", "STEP", "CYCLE", "RESET"}:
            return self._command(action)
        if action == "INPUT":
            return self._command(f"INPUT {int(kwargs['value'])}")
        if action == "SUB":
            return self._command(f"SUB {int(bool(kwargs.get('enabled')))} {int(kwargs.get('value', 0))}")
        if action == "TRAP":
            return self._command(f"TRAP {int(bool(kwargs.get('enabled')))} {int(kwargs.get('address', 0))}")
        if action == "POKE":
            return self._command(f"POKE {int(kwargs['address'])} {int(kwargs['value'])}")
        if action == "CAPTURE":
            return self._command(f"CAPTURE {int(kwargs.get('cycles', 512))}")
        if action == "BURST":
            return self._command(f"BURST {int(kwargs.get('cycles', 1200))}")
        raise ValueError(f"Unsupported action: {action}")

    def tty_send(self, text: str, cr: bool = False, poll_cycles: int = 0) -> dict[str, Any]:
        payload = text + ("\r" if cr else "")
        for ch in payload:
            self._command(f"TTYIN {ord(ch) & 0xFF}")
        if poll_cycles > 0:
            return self.run_cycles(poll_cycles)
        return self._command("STATE")

    def read_memory(self, address: int, length: int = 16) -> dict[str, Any]:
        if not 0 <= address < 16384 or not 1 <= length <= 256:
            raise ValueError("memory query requires address 0..16383 and length 1..256")
        return self._command(f"PEEK {address} {length}", update_state=False)

    def close(self) -> None:
        if self._process.poll() is None and self._process.stdin is not None:
            try:
                self._process.stdin.write("QUIT\n")
                self._process.stdin.flush()
                self._process.wait(timeout=2)
            except Exception:
                self._process.terminate()
