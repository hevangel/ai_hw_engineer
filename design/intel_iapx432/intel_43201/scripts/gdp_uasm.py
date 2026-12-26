"""Assembler for the GDP microprogram (spec/chip_interface.md, section 5).

Source: one microinstruction a line, "label:" before it, ";" starts a comment.
".entry NAME page [kind] [flow]" names the operator that a routine executes and its manual page.
kind says how the last operand is used: read, write (the default), modify, or late: written, but the
routine changes the stack pointer first, so FORM does not look for room on the stack. flow marks an
operator that can replace the instruction pointer. They go to Assembler.attributes.
".routine NAME page" names a routine that the 43201 starts by itself; it goes to Assembler.routines.
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = os.path.join(HERE, "..", "spec")
FAULTS = os.path.join(HERE, "..", "..", "intel_43202", "spec", "gdp_r32_faults.tsv")
ROM_WORDS = 4096
NAMES = {
    "c": {"AL": 0, "T": 1, "F": 2, "IPC": 3, "ALARM": 4},
    "z": {"1": 0, "2": 1, "4": 2, "8": 3, "10": 4},
    "p": {"DP": 0, "AP": 1, "SLOT": 2, "ICT": 3},
}
SPECIAL = {"SP": 0, "IP": 1, "DAI": 2, "CTX_STATUS": 3, "PRCS_STATUS": 4, "PRCS_ID": 5, "PSOR_ID": 6,
           "PSOR_STATUS": 7, "PRCS_CLOCK": 8, "SYS_CLOCK": 9, "FAULT_CODE": 10, "FAULT_SEL": 11,
           "FAULT_DISP": 12, "LEVEL": 13, "TARGET": 14, "NEXT_IP": 15, "PRE_SP": 16, "POST_SP": 17, "FAULT_STATUS": 18,
           "QUIET": 19, "NEW_SP": 20, "NEW_IP": 21, "NEW_DAI": 22,
           "MEM_SEL": 23}
WIDE = {"A": 0, "B": 1, "R": 2}                      # W field of an 8- or 10-byte LD or ST


class AsmError(Exception):
    pass


def tsv(path):
    head = None
    with open(path) as f:
        for line in f:
            if line.startswith("#") or not line.strip():
                continue
            cells = line.rstrip("\n").split("\t")
            if head is None:
                head = cells
            else:
                yield dict(zip(head, cells))


def fault_codes():
    return {r["fault"].removesuffix(" Fault"): int(r["ll"], 2) << 9 | int(r["eeee"], 2) for r in tsv(FAULTS)}


def data_codes():
    return {(r["field"], r["name"]): int(r["code"]) for r in tsv(os.path.join(SPEC, "data_operations.tsv"))}


def table():
    return {r["name"]: r for r in tsv(os.path.join(SPEC, "microinstructions.tsv"))}


def width(pattern, letter):
    return pattern.count(letter)


def put(pattern, letter, value):
    """Place a field value into the positions of its letter."""
    out, n = 0, width(pattern, letter)
    for i, ch in enumerate(pattern):
        if ch == letter:
            n -= 1
            out |= (value >> n & 1) << 15 - i
    return out


def get(pattern, letter, word):
    out = 0
    for i, ch in enumerate(pattern):
        if ch == letter:
            out = out << 1 | word >> 15 - i & 1
    return out


def fixed(pattern):
    return int("".join(c if c == "1" else "0" for c in pattern), 2), \
        int("".join("1" if c in "01" else "0" for c in pattern), 2)


class Assembler:
    def __init__(self):
        self.ops, self.faults, self.attributes, self.routines = table(), fault_codes(), {}, {}
        self.data = data_codes()

    def number(self, letter, text, labels, here):
        if letter == "f" and text[0].isalpha():
            return self.faults[text.replace("_", " ")]
        if letter in "ao":
            if text in labels:
                return labels[text] - (here if letter == "o" else 0)
        if letter in NAMES and text in NAMES[letter]:
            return NAMES[letter][text]
        if letter == "d" and text in WIDE:
            return WIDE[text]
        if text in SPECIAL:
            return SPECIAL[text]
        if text[0] in "WS" and text[1:].isdigit():
            return int(text[1:])
        return int(text, 0)

    def assemble(self, text):
        lines, labels, entries, at = [], {}, {}, 0
        for no, raw in enumerate(text.splitlines(), 1):
            line = raw.split(";")[0].strip()
            while ":" in line:
                label, line = (x.strip() for x in line.split(":", 1))
                if label in labels:
                    raise AsmError(f"line {no}: label {label} twice")
                labels[label] = at
            if not line:
                continue
            name, *args = line.replace(",", " ").split()
            if name == ".routine":
                self.routines[args[0]] = at
                continue
            if name == ".entry":
                if set(args[2:]) - {"read", "write", "modify", "late", "flow"} or args[0] in entries:
                    raise AsmError(f"line {no}: {line}")
                entries[args[0]] = (at, args[1])
                self.attributes[args[0]] = set(args[2:])
                continue
            if name not in self.ops or self.ops[name]["source"] != "rom":
                raise AsmError(f"line {no}: {name}")
            words = 1 if self.ops[name]["extension"] == "-" else 2
            lines.append((no, at, words, name, args))
            at += words
        if at > ROM_WORDS:
            raise AsmError(f"{at} words do not fit")
        rom, listing = [], []
        for no, here, words, name, args in lines:
            op = self.ops[name]
            letters = [] if op["fields"] == "-" else op["fields"].split()
            if name == "DATA" and len(args) == 2:
                args = [*args, "C"]                   # code 0: as the first operand
            if len(letters) != len(args):
                raise AsmError(f"line {no}: {name} takes {letters}")
            patterns = [op["first"]] + ([op["extension"]] if words == 2 else [])
            out = [fixed(p)[0] for p in patterns]
            for letter, arg in zip(letters, args):
                relative = name == "BC" and letter == "o"
                try:
                    v = self.data["t" if letter == "u" else letter, arg] if name == "DATA" else self.number(letter if relative or letter != "o" else "-", arg, labels, here + words)
                except (ValueError, KeyError):
                    raise AsmError(f"line {no}: {arg}") from None
                if letter == "w" and name in ("EXT", "INS"):
                    v -= 1
                n = sum(width(p, letter) for p in patterns)
                low, high = (-(1 << n - 1), (1 << n - 1) - 1) if relative else (0, (1 << n) - 1)
                if not low <= v <= high:
                    raise AsmError(f"line {no}: {arg} out of range")
                for i, p in enumerate(patterns):
                    out[i] |= put(p, letter, v)
            rom += out
            listing.append((here, out, name, args))
        return rom, entries, listing, labels

    def decode(self, rom, at):
        """The microinstruction at an address: name, fields, words."""
        for name, op in self.ops.items():
            patterns = [op["first"]]
            if op["extension"] != "-" and name != "FORM":
                patterns.append(op["extension"])
            words = rom[at:at + len(patterns)]
            if len(words) == len(patterns) and all(w & fixed(p)[1] == fixed(p)[0] for p, w in zip(patterns, words)):
                f = {x: get(p, x, w) for p, w in zip(patterns, words) for x in set(p) - set("01")}
                return name, f, len(patterns)
        raise AsmError(f"word {rom[at]:04x} at {at:03x} is not a microinstruction")
