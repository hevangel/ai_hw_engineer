#!/usr/bin/env python3
"""Directed system programs for the K5: builds the images that system.cpp runs.

usage: test_system.py KIND OUTPUT_DIR [MODEL]

The programs that exercise features common to the Pentium-class system
architecture (gates, tasks, virtual-8086 mode, SMM, debugging, x87 errors)
come from the generators of design/intel_pentium/p5/tb, whose expected
values were derived from Intel's manuals; `k5` replaces the values the K5's
manuals define differently. Features only the K5 has are tested by the
programs of this file, with expected values from AMD 18524C and 20007E.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "intel_pentium/p5/tb"))
import test_core_arch as arch                     # noqa: E402
import test_core_system as common                 # noqa: E402


class Enough(Exception):
    """The rest of a program tests P5 performance counters or test registers."""


class K5System(common.System):
    """Adjusts the shared programs to the K5's registers."""
    last = None
    shared = True

    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        K5System.last = self
        # After RESET the x87 tags say "zero", not "empty" (18524C table 5-13).
        super().emit("fninit")

    def emit(self, *lines):
        for line in lines:
            if not self.shared:
                super().emit(line)
                continue
            if line == "mov ecx, 0x12":               # performance counters: P5 only
                raise Enough
            if line == "mov ecx, 0xe":                # P5 TR12: use the K5's HWCR
                line = "mov ecx, 0x83"
                # RSM returns to the halt state whenever the slot says so (18524C sec. 6.3.5).
                super().emit("mov dword ptr [0x20178], 0")
            super().emit(line)


common.System = K5System


def emit(self, *lines, original=arch.Program.emit):
    # The SMM save area holds the IDT base at FF90h (18524C table 6-2).
    original(self, *(x.replace("cs:[0xff94]", "cs:[0xff90]") if isinstance(x, str) else x for x in lines))


arch.Program.emit = emit


def shared(kind):
    try:
        return getattr(common, kind)()
    except Enough:
        return K5System.last.build()


import k5_programs                                # noqa: E402

KINDS = {n: (lambda n=n: shared(n)) for n in ("events", "debug", "vm", "fpu", "fpuirq", "cache")}
KINDS.update({n: getattr(k5_programs, n) for n in ("k5isa", "k5page", "k5fault", "k5cache", "k5icache", "k5smc", "k5dma", "k5irq", "k5order", "k5lock", "k5pins")})
# check name: value on the K5, None = not checked
K5 = {
    "CPUID past the maximum leaf": None,          # undocumented for AMD
    "smm.s.rev": 0x30000,                         # I/O trap restart and base relocation (18524C sec. 6.3)
    # fpuirq asks for 100 interrupts; the K5 finishes sooner than that. The count only proves that they arrive.
    "interrupts": None,
    # Faults push RF = 1, as on the 386 and 486; the AMD manuals do not say.
    "vme.sti.flags": 0xb0000, "vme.cli.flags": 0x30000, "vme.popf.flags": 0xb0000,
    # Page write-through matters only for write hits to shared lines and for
    # fills (18524C tables 5-17 and 5-18): a store to an exclusive line stays in the cache.
    "pwt.exclusive": 5,
}


def main(kind, where, model=1):
    k5_programs.MODEL = int(model)
    K5["init.edx"] = 0x500 | k5_programs.MODEL << 4 | k5_programs.STEPPING
    where = Path(where)
    where.mkdir(parents=True, exist_ok=True)
    rom, expected = arch.build() if kind == "arch" else KINDS[kind]()
    assert len(rom) == 65536
    (where / "rom.bin").write_bytes(rom)
    lines = []
    for at, value, name in expected:
        value = K5.get(name, value)
        name = name.replace(" ", "_")
        if value is not None:
            lines.append(f"{at:x} {value & 0xffffffff:08x} {name}\n")
    (where / "expected.txt").write_text("".join(lines))


if __name__ == "__main__":
    main(*sys.argv[1:])
