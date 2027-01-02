#!/usr/bin/env python3
"""Interrupts, Halt, Stop Grant, shutdown, INIT#, A20M#, debugging, SMM, CPUID and model-specific registers (specification 8.14 to 8.18).

usage: test_events.py SIMULATOR SEED COUNT [-v] [NAME.. | I/N]    a name may end with *; I/N: each Nth rule from rule I on. COUNT is not used

The rules are programs with changes of pins and what has to be seen at the bus, in order. Most are those of the K6
(test_pins.py there, with sources); CHANGED and OWN below have what is different or new, from the documents that the specification names.
"""
import os
import pathlib
import re
import subprocess
import sys
import types

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import event_rules  # noqa: E402

HERE = pathlib.Path(__file__).resolve().parent
K6 = pathlib.Path(os.environ.get("K6_TB", HERE.parents[2] / "amd_k6/amd_k6/tb"))
SIM, SEED = sys.argv[1], int(sys.argv[2])
BUS = pathlib.Path(SIM).parent.name[:3] == "bus"
FLAGS = 32768 + 65536 + 131072                  # REAL, HALT, EVENTS of l1.cpp
PORTS = 0x1FC000000
VECTOR = {"X_UD": 6, "X_NM": 7, "X_LONG": 13, "X_GP": 13, "X_SS": 12, "X_DE": 0, "X_BR": 5, "X_AC": 17, "X_GPS": 13, "X_SSS": 12, "X_NPS": 11, "X_TS": 10, "X_DB": 1, "X_GD": 1, "X_MC": 18}
NAMES = re.findall(r"X_\w+", re.sub(r"//.*", "", re.search(r"typedef enum logic \[4:0\] \{([^}]*)\} exc_t", (HERE.parent / "src/k7_pkg.sv").read_text()).group(1)))
PINS = ["intr", "nmi", "smi", "init", "stpclk", "a20m", "one", "two"]                     # the last: wrong bits in the L2 and on the bus
K6_A20M = 0x2000                                # a flag of its programs: A20M# is low
NO_L2, FLIPS = 0x4000000, 0x8000000             # new flags
RACE, RACE2 = 0x10000000, 0x40000000            # another processor adds to the words at 2E000h and 2E002h; 2E03Eh and 2E040h, in two lines
# No FLUSH#, no EWBE#, no inquiries; registers, bits and numbers that only the K6 has; the coprocessor comes with step 8
LEAVE = re.compile(r"^(stpclk\.twice|model7\.(not-in|cpuid|init)|clock\.|flush\.|stpclk\.after-writes|mmx\.|x87|ferr|ignne|fpu|nm\.|esc\.|env\.|smc\.|db\.|mf\.|reset$|hlt\.stpclk$|cpuid\.[0-9a-f]+$|init\.keeps|rsm\.bad-cr4-bit5|msr\.(mcar|mctr|tr12|whcr)|ret\.count)")
IDEAL = 0x40
number = 0


def command(text):
    global number
    number += 1
    lines = text.splitlines()
    p = lines[0][1:].split()
    k6, seed, count = int(p[0], 16), int(p[1], 16), int(p[3], 16)
    fast = k6 & IDEAL
    wait = k6 >> 16 & 255 if fast else 0
    flags = FLAGS | (0 if fast and not wait else 2) | (64 if number % 2 else 0) | (128 if k6 & NO_L2 else 0) | (2048 if k6 & FLIPS else 0)
    out = ["P %d %s %d %d 0 0 0 0 0 0 0 0" % (flags, p[2], seed + 1000 * SEED + wait, count * 4)]
    if k6 & K6_A20M:
        out.append("A 5 w 90 1 0")
    if k6 & (RACE | RACE2):
        out.append("N 3 2e000 2e002" if k6 & RACE else "N 3 2e03e 2e040")
    for x in lines:
        if x[0] == "M":
            a, data = x[1:].split()
            out.append("M %x %s" % (int(a, 16), data))
        elif x[0] == "V":
            out.append("K %d" % int(x[1:], 16))
        elif x[0] == "A":
            pin, kind, a, delay, width = x[1:].split()
            out.append("A %d %s %s %d %d" % (PINS.index(pin), kind, a, int(delay, 16), int(width, 16)))
    return "\n".join(out + ["T c0010010 1c0000", "T c001001a %x" % (0x3FF800000 if BUS else 0xFFF800000), *["T %x 1e1e1e1e1e1e1e1e" % x for x in (0x250, 0x258, 0x259, *range(0x268, 0x270))], "T 2ff c06", "X", ""])


def translate(text, output):
    """The lines of the K6 bench: see its core.cpp"""
    now, lines = bytearray(0x50000), []
    for x in text.splitlines():
        if x[0] == "M":
            a, data = x[1:].split()
            data = bytes.fromhex(data)
            if int(a, 16) < len(now):
                now[int(a, 16):int(a, 16) + len(data)] = data
    ended, pcs = False, []
    for w in output:
        if w[0] == "C":
            pcs = [int(x) for x in w[2:]]
            lines += [["c", "1", "%x" % pc, "0"] for pc in pcs]
        elif w[0] == "z":
            x = int(w[1], 16)
            lines.append({0: ["z", "1", "0"], 1: ["z", "4", "0"], 0x120002: ["z", "4", "10"], 0x10002: ["z", "8", "0"], 0x20002: ["z", "2", "0"]}.get(x, ["z", "%x" % x, "?"]))
        elif w[0] == "y":
            lines.append(w)
        elif w[0] == "U" and int(w[1]) == 0x1F8000000:
            lines += [["a", "0", "10"], ["a", "0", "1"]] if w[2] == "1" else [["error:", "acknowledge"] + w]
        elif w[0] == "U" and int(w[1]) >= PORTS:
            lines.append(["i", "%x" % (int(w[1]) + (int(w[2]) & -int(w[2])).bit_length() - 1 - PORTS & 0xFFFF), "%x" % int(w[2])])
        elif w[0] == "E":
            name, eip, cr2, code, by, what = NAMES[int(w[1])], *map(int, w[2:7])
            if name == "X_DPAGE":
                lines.append(["x", "%x" % eip, "%x" % cr2, "%x" % code])
            elif name in VECTOR:
                lines.append(["x", "%x" % eip, "%x" % VECTOR[name], "20"])
        elif w[0] == "W":
            a, be, v = int(w[1]), int(w[2]), int(w[3])
            if a < PORTS:
                for i in range(8):
                    if be >> i & 1 and a + i < len(now):
                        now[a + i] = v >> 8 * i & 255
            else:
                first = (be & -be).bit_length() - 1
                if a + first == PORTS + 0xFE:
                    ended = True
                lines.append(["o", "%x" % (a + first - PORTS & 0xFFFF), "%x" % be, "%x" % (v >> 8 * first)])
        elif w[0] == "O":
            a, v = int(w[1]), int(w[2])
            for i in range(8):
                if a + i < len(now):
                    now[a + i] |= v >> 8 * i & 255
        elif w[0] == "!":
            lines.append(["error:"] + w[1:])
    lines += [["m", "%x" % a, now[a:a + 32].hex()] for a in range(0, len(now), 32)]
    return lines if ended else lines + [["ended", "0"]]


def simulate(programs, fill=None):
    if not programs:
        return [], []
    out = subprocess.run([SIM], input="".join(map(command, programs)), capture_output=True, text=True)
    parts, one = [], []
    for line in out.stdout.splitlines():
        if line[0] == ".":
            parts.append(one)
            one = []
        elif line[0] in "CzyUEWO!":
            one.append(line.split())
    assert out.returncode == 0 and len(parts) == len(programs), (out.returncode, out.stderr[-300:], len(parts), len(programs))
    return [translate(t, x) for t, x in zip(programs, parts)], []


def load():
    """test_pins.py with this processor's numbers"""
    core = types.ModuleType("test_core")
    core.simulate, core.SPACE, core.PINS, core.SMM = simulate, 0, 0, ""
    core.poke = lambda memory: "".join("M%x %s\n" % (a, data.hex()) for a, data in memory)
    sys.modules["test_core"] = core
    sys.path.insert(0, str(K6))
    os.environ["GEN"] = "2"
    source = (K6 / "test_pins.py").read_text()
    # RESET# leads to FFFFFFF0h: memory there has the jump that AT_RESET writes near 16 MB for the K6
    for a, b in (("SIGNATURE = (0x562, 0x580, 0x58C)[GEN]", "SIGNATURE = 0x612"), ("EFER = 2 if GEN == 2 else 0", "EFER = 0"),
                 ("\"r\", 0x140, 0x0142", "\"r\", 0x142, 0x0142"), ("\"r\", 0x140, 0x0144", "\"r\", 0x144, 0x0144"),     # reads show the first byte, too
                 ("int(x[1], 16) & ~7 == port for", "int(x[1], 16) == port for"),
                 ("pins=[(\"intr\", 20, 9000 if allowed else 200)]", "pins=[(\"intr\", 60, 9000 if allowed else 200)]"),       # OUT looks at the I/O map first
                 ("(0x80 if GEN < 2 else 0x100)", "0x200"),                          # PAE and PCE exist
                 ("0xFF5C: 0xF1, 0xFF58: 0, 0xFF54: 0x1FFFF", "0xFF5C: 0x8F1, 0xFF58: 0, 0xFF54: 0x1F"),     # G and pages, as the descriptor has them (A113)
                 ("0xFF68: 0x4F6", "0xFF68: 0x4F7"),                                 # with the accessed bit that the load set
                 ("0xFF90: 0, 0xFF8C: 0x3FF,", "0xFF90: 0, 0xFF8C: 0xFFFF,"),         # limit after RESET# (specification 4.4)
                 ("    return out + poke(chunks) + \"E\\n\"", "    if r.get(\"at_reset\"):\n        chunks.append((0xFFFFFFF0, b\"\\xea\" + struct.pack(\"<HH\", r[\"at_reset\"], 0)))\n    return out + poke(chunks) + \"E\\n\""),
                 ("    with open(path + \".bin\", \"rb\") as f:\n        return f.read(), names", "    r[\"at_reset\"] = names.get(\"init\")\n    with open(path + \".bin\", \"rb\") as f:\n        return f.read(), names")):
        assert source.count(a) == 1, a
        source = source.replace(a, b)
    pins = types.ModuleType("pins")
    pins.__file__ = str(K6 / "test_pins.py")
    exec(compile(source, pins.__file__, "exec"), pins.__dict__)
    return pins


def own(p):
    """Rules of this processor, and the K6's where something else has to come out"""
    rule = p.rule
    event_rules.cpuid(rule)
    # A random program of seed 121: memory forms had the length of one, and raised exception 6
    for m in (0x26, 0x66, 0xA6, 0x36):                      # INC ESI shows that the next instruction begins behind the mod r/m byte
        rest = "incl %esi\n movl %esi, %eax\n outl %eax, $0x80"
        rule("mov-dr.mod-%02x" % m, "A118", "movl $0x11, %%eax\n movl %%eax, %%dr2\n .byte 0x0F, 0x21, 0x%02X\n %s" % (m & 0xC7 | 0x10, rest), "0x12")
        rule("mov-cr.mod-%02x" % m, "A118", ".byte 0x0F, 0x20, 0x%02X\n %s" % (m & 0xC7, rest), None,
             check=lambda got, n, m, w: None if len(got) == 1 and got[0] - 1 & 0x8000003F == 0x10 else "got %s" % got)
    event_rules.registers(rule)
    event_rules.times(rule, BUS)
    event_rules.tsc_halves(rule)
    event_rules.counters(rule, BUS)
    event_rules.levels(p.pm, p.pmx, p.LEVEL0, p.END)
    event_rules.flushes(rule)
    event_rules.init(rule, p.BIG, p.AT_RESET, p.GDT)
    event_rules.machine_check(rule, p.pmx, BUS)
    event_rules.saved_flags(rule)
    event_rules.halt_again(rule)
    event_rules.locks(rule, BUS)
    # Found missing by planted faults: a port instruction is the last one only until something else happens; one that is repeated has met no breakpoint yet
    rule("io-trap.after-grant", "DS 10.8", "outb %al, $0x40\n say $1", "G S 0 s 1", [("stpclk", "w", 0x40, 0, 400), ("smi", "w", 0x40, 200, 4)], latency=(8, 12), smm=p.SEE.format("0xA4"))
    for again in (0, 1):
        p.debug("io.smi" + ".again" * again, "DS 10.7, 11.5: a repeated port instruction", p.IOBP + p.dr(dr0=0x42, dr7=p.bp(0, 2, 1)) + "x: outb %al, $0x42\n y: nop",
                "S 2 s 1:y 1", pins=[("smi", "w", 0x42, 0, 4)], latency=(8, 12), smm=p.MAP + "movw $0xFF, (%ebx)\n" * again + "say $2\n rsm\n")
    # DS figure 3: from Halt to Stop Grant and back. ASSUMPTION A101
    rule("hlt.stpclk", "DS figure 3, A101", "go\n hlt\n n: say $1", "H G H 2:n 1", [("stpclk", 40, 400), ("nmi", 3000, 4)])
    rule("hlt.stpclk-intr", "DS figure 3", "sti\n go\n hlt\n n: say $1", None, [("stpclk", 40, 900), ("intr", 300, 9000)],
         check=lambda got, n, m, w: None if [x for x in got if x != "H"] == ["G", "A", 21 << 16 | n["n"], 1] else "got %s" % got)
    rule("stpclk.twice", "DS 4.1", "go\n spin\n say $1", "G G 1", [("stpclk", 20, 400), ("stpclk", 700, 400)])
    rule("a20m", "DS table 2: bit 20 is 0", "movl $0x111, 0xB20\n go\n spin\n " + p.BIG + "movl $0x100B20, %esi\n movl $0x222, (%esi)\n say 0xB20", "0x222", flags=K6_A20M, extra=p.GDT)
    rule("a20m.twice", "DS table 2", p.BIG + "movl $0x111, 0xB20\n movl $0x100B20, %esi\n movl $0x333, (%esi)\n go\n spin\n say (%esi)\n outb %al, $0x98\n spin2: movw $1200, %cx\n 1: loop 1b\n say (%esi)",
         "0x111 0x333", [("a20m", "w", 0x90, 20, 0), ("a20m", "w", 0x98, 1, 1)], extra=p.GDT)


def main():
    p = load()
    p.RULES[:] = [r for r in p.RULES if not LEAVE.match(r["name"]) and not any(x[0] in ("flush", "inquiry") for x in r["pins"])]
    own(p)
    if os.environ.get("WITHOUT"):
        p.RULES[:] = [r for r in p.RULES if not any(x[0] in os.environ["WITHOUT"].split() for x in r["pins"])]

    def safe(check):
        def call(got, *more):
            try:
                return check(got, *more)
            except (ValueError, IndexError, StopIteration, TypeError) as e:
                return "%s: got %s" % (e, got)
        return call
    if BUS:                                     # slower, and the bus has times of its own
        for r in p.RULES:
            r["seeds"], r["latency"] = 1, r["latency"][:1]
            if any(x[0] == "stpclk" for x in r["pins"]):     # a level that has to last until the grant
                r["pins"] = [(*x[:-2], x[-2] * 10, x[-1] * 10) for x in r["pins"]]
            if r["name"] == "hlt.after-hlt":           # the handler comes from memory, the second HLT behind it
                r["pins"] = [(n, 5 * d, w) for n, d, w in r["pins"]]
            # Behind the write that says `go`: it is complete some 100 clocks after it began, and the code behind it can take
            # more than 1,000 to come. The programs wait for the pin, but not those
            # that try each clock of a short program
            r["pins"] = [(x[0], x[1] + (300 if "sweep" in r["name"] else 2000), x[2]) if len(x) == 3 else x for x in r["pins"]]
    part = [a for a in sys.argv[4:] if re.fullmatch(r"\d+/\d+", a)]
    if part:
        i, n = map(int, part[0].split("/"))
        p.RULES[:] = p.RULES[i::n]
        sys.argv.remove(part[0])
    for r in p.RULES:
        r["check"] = r["check"] and safe(r["check"])
    if "-l" in sys.argv:
        print(*[r["name"] for r in p.RULES], sep="\n")
        return 0
    sys.argv[1:] = [SIM] + [x for x in sys.argv[4:]]
    return p.main()


if __name__ == "__main__":
    sys.exit(main())
