"""Shared IBM PC/XT/PS2 Set-1 DOS console helpers (adapter-based)."""
from __future__ import annotations

import re
from typing import Callable

LETTERS = dict(
    zip(
        "qwertyuiopasdfghjklzxcvbnm",
        [16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 30, 31, 32, 33, 34, 35, 36, 37, 38, 44, 45, 46, 47, 48, 49, 50],
    )
)
SCAN = {
    **LETTERS,
    **dict(zip("1234567890", range(2, 12))),
    " ": 57,
    "\r": 28,
    "-": 12,
    "=": 13,
    ",": 51,
    ".": 52,
    "/": 53,
    ";": 39,
    "[": 26,
    "]": 27,
    "'": 40,
}
SHIFT = {
    ":": ";",
    '"': "'",
    "*": "8",
    "(": "9",
    ")": "0",
    "+": "=",
    "?": "/",
    "!": "1",
    "<": ",",
    ">": ".",
}


def screen_text(state: dict, *, vram_offset: int = 0, vram_mask: int = 16383) -> str:
    """Decode an 80x25 or 40x25 text-mode screen from a simulator state dict."""
    ram = bytes.fromhex(state["vram"])
    cols = 80 if state["mode"] & 1 else 40
    start = ((state["crtc"][12] << 8) | state["crtc"][13]) * 2
    rows = []
    for row in range(25):
        chars = []
        for col in range(cols):
            ch = ram[vram_offset + ((start + 2 * (row * cols + col)) & vram_mask)]
            chars.append(chr(ch) if 32 <= ch < 127 else " ")
        rows.append("".join(chars))
    return "\n".join(rows)


def is_dos_prompt(text: str, drive: str = "A") -> bool:
    """Return True if ``text`` ends with a DOS prompt for ``drive`` (e.g. ``A>`` or ``C\\>``)."""
    return bool(re.search(rf"{re.escape(drive)}(?:\\)?>$", text.rstrip()))


def keystrokes(text: str) -> list[int]:
    """Encode ASCII text into PC Set-1 make/break scan codes."""
    codes: list[int] = []
    for char in text:
        shifted = char in SHIFT or char.isupper()
        key = SCAN[SHIFT.get(char, char.lower())]
        if shifted:
            codes.append(42)
        codes.extend((key, key | 128))
        if shifted:
            codes.append(170)
    return codes


def type_text(command: Callable[[str], dict], text: str) -> dict | None:
    """Send Set-1 scan codes for ``text`` through a simulator ``command`` callback."""
    last = None
    for code in keystrokes(text):
        last = command(f"KEY {code}")
    return last
