"""Reusable DOS/BASIC/EDLIN workload runners parameterized by a machine adapter.

Adapters decouple *what* software checks run from *how* a specific RTL system
boots, renders text VRAM, injects scan codes, and exports disk images.
"""
from __future__ import annotations

import re
from typing import Callable, Protocol

from software.suites.dos_console import is_dos_prompt


class DosAdapter(Protocol):
    """Minimal interface a system or CPU testbench implements to reuse DOS workloads."""

    def type_text(self, text: str) -> None: ...
    def wait(self, predicate: Callable[[dict, str, str], bool], label: str, limit: int = 120_000_000) -> str: ...
    def send_key(self, scan_code: int) -> None: ...


def basic_ready(text: str) -> bool:
    """Return True when IBM BASIC/BASICA shows ``Ok`` (ignoring its row-25 key legend)."""
    lines = text.splitlines()
    if lines and lines[-1].startswith("1LIST"):
        lines.pop()
    return next((line.strip() for line in reversed(lines) if line.strip()), "") == "Ok"


def wait_dos_prompt(adapter: DosAdapter, drive: str, label: str, limit: int = 120_000_000) -> str:
    """Wait until keyboard queue drains and ``<drive>>`` is visible."""
    return adapter.wait(
        lambda s, t, h: s.get("keysQueued", 0) == 0 and is_dos_prompt(t, drive),
        label,
        limit,
    )


def run_dir_check(
    adapter: DosAdapter,
    *,
    drive: str = "A",
    args: str = "",
    expect_pattern: str = r"COMMAND\s+COM",
) -> str:
    """Run ``DIR`` and verify ``expect_pattern`` appears before returning to the prompt."""
    cmd = f"dir {args}\r" if args else "dir\r"
    adapter.type_text(cmd)
    return adapter.wait(
        lambda s, t, h: s.get("keysQueued", 0) == 0
        and bool(re.search(expect_pattern, h))
        and is_dos_prompt(t, drive),
        f"DIR {args or drive + ':'}",
    )


def run_basic_expression(
    adapter: DosAdapter,
    *,
    expr: str = "6*7",
    expected: str = "42",
    command: str = "basic",
    drive: str = "A",
) -> None:
    """Launch BASIC, evaluate ``expr``, verify ``expected``, and return to DOS."""
    adapter.type_text(f"{command}\r")
    adapter.wait(
        lambda s, t, h: "Ok" in t and "BASIC" in t.upper(),
        f"launch {command}",
    )
    adapter.type_text(f"print {expr}\r")
    adapter.wait(
        lambda s, t, h: s.get("keysQueued", 0) == 0
        and bool(re.search(rf"\b{re.escape(expected)}\b", t))
        and basic_ready(t),
        f"BASIC print {expr}",
    )
    adapter.type_text("system\r")
    wait_dos_prompt(adapter, drive, f"{command} returns to DOS")


def send_ctrl_z(adapter: DosAdapter) -> None:
    """Send physical Ctrl+Z (Set-1 scan codes) followed by Enter."""
    for code in (29, 44, 172, 157):
        adapter.send_key(code)
    adapter.type_text("\r")


def run_edlin_edit_and_backup(
    adapter: DosAdapter,
    *,
    edlin_cmd: str,
    target_path: str,
    disk_files: Callable[[], dict[bytes, bytes]],
    key_name: bytes,
    bak_name: bytes,
    drive: str = "C",
) -> None:
    """Create and edit a file in EDLIN, independently checking CR/LF/1Ah and ``.BAK`` bytes."""
    def editor(label: str) -> str:
        return adapter.wait(
            lambda s, t, h: s.get("keysQueued", 0) == 0 and t.rstrip().splitlines()[-1].strip() == "*",
            label,
        )

    adapter.type_text(f"{edlin_cmd} {target_path}\r")
    editor("EDLIN new file")
    adapter.type_text("i\r8086 REAL SOFTWARE\rSECOND LINE\r")
    send_ctrl_z(adapter)
    editor("EDLIN finishes insertion")
    adapter.type_text("e\r")
    wait_dos_prompt(adapter, drive, "EDLIN saves new file")
    original = b"8086 REAL SOFTWARE\r\nSECOND LINE\r\n\x1a"
    actual = disk_files()
    assert actual[key_name] == original, f"{key_name!r} mismatch: {actual[key_name]!r}"

    adapter.type_text(f"{edlin_cmd} {target_path}\r")
    editor("EDLIN reopens file")
    adapter.type_text("2d\r2i\rREPLACED LINE\r")
    send_ctrl_z(adapter)
    editor("EDLIN replaces line 2")
    adapter.type_text("e\r")
    wait_dos_prompt(adapter, drive, "EDLIN saves edited file and backup")
    edited = disk_files()
    assert edited[key_name] == b"8086 REAL SOFTWARE\r\nREPLACED LINE\r\n\x1a"
    assert edited[bak_name] == original


def prime_oracle(limit: int = 1000) -> tuple[int, int]:
    """Independent trial-division oracle returning ``(count, sum)`` of primes <= ``limit``."""
    primes = [n for n in range(2, limit + 1) if all(n % d for d in range(2, n))]
    return len(primes), sum(primes)
