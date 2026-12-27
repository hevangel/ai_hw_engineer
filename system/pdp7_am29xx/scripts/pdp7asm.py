#!/usr/bin/env python3
"""Minimal two-pass PDP-7 assembler for the test programs.

Syntax:
    / comment
    *200            set the location counter (octal)
    start go        start address for the image
    tag, lac i ptr  a label (DEC "tag," or "tag:") then a statement
    lac x+1         terms separated by blanks are ORed; a term is
                    symbol/number/./term+term/term-term
    -5              a data word (two's complement in 18 bits)

Numbers are octal; a trailing "." makes one decimal (10. = 012).
The permanent symbols are SIMH's PDP-7 symbol table (pdp18b_sys.c).

Usage: pdp7asm.py SRC IMAGE [SIMH_SCRIPT]
"""
import re
import sys

PERM = {
    "cal": 0o000000,
    "dac": 0o040000,
    "jms": 0o100000,
    "dzm": 0o140000,
    "lac": 0o200000,
    "xor": 0o240000,
    "add": 0o300000,
    "tad": 0o340000,
    "xct": 0o400000,
    "isz": 0o440000,
    "and": 0o500000,
    "sad": 0o540000,
    "jmp": 0o600000,
    "law": 0o760000,
    "lacq": 0o641002,
    "lacs": 0o641001,
    "abs": 0o644000,
    "gsm": 0o664000,
    "lmq": 0o652000,
    "mul": 0o653100,
    "muls": 0o657100,
    "div": 0o640300,
    "divs": 0o644300,
    "idiv": 0o653300,
    "idivs": 0o657300,
    "frdiv": 0o650300,
    "frdivs": 0o654300,
    "norm": 0o640400,
    "norms": 0o660400,
    "muy": 0o640100,
    "dvi": 0o640300,
    "nmi": 0o640400,
    "nmis": 0o660400,
    "lrs": 0o640500,
    "lrss": 0o660500,
    "lls": 0o640600,
    "llss": 0o660600,
    "als": 0o640700,
    "alss": 0o660700,
    "eae": 0o640000,
    "clsf": 0o700001,
    "iof": 0o700002,
    "ion": 0o700042,
    "clof": 0o700004,
    "clon": 0o700044,
    "rsf": 0o700101,
    "rrb": 0o700112,
    "rcf": 0o700102,
    "rsa": 0o700104,
    "rsb": 0o700144,
    "psf": 0o700201,
    "pcf": 0o700202,
    "psa": 0o700204,
    "psb": 0o700244,
    "pls": 0o700206,
    "ksf": 0o700301,
    "krb": 0o700312,
    "kcf": 0o700302,
    "iors": 0o700314,
    "ioos": 0o700304,
    "tsf": 0o700401,
    "tcf": 0o700402,
    "tpc": 0o700404,
    "tls": 0o700406,
    "idve": 0o700501,
    "idra": 0o700502,
    "idrs": 0o700504,
    "idsi": 0o700601,
    "idca": 0o700602,
    "idrd": 0o700604,
    "idla": 0o700606,
    "idsp": 0o700701,
    "idrc": 0o700702,
    "idcf": 0o700704,
    "idhe": 0o701001,
    "idsc": 0o701002,
    "idrp": 0o701004,
    "lpsf": 0o706501,
    "lpcb": 0o706502,
    "lpcd": 0o706522,
    "lpl2": 0o706526,
    "lpld": 0o706546,
    "lpl1": 0o706566,
    "lpef": 0o706601,
    "lpcf": 0o706602,
    "lppb": 0o706606,
    "lpls": 0o706626,
    "lpps": 0o706646,
    "drlr": 0o706006,
    "drlw": 0o706046,
    "drss": 0o706106,
    "drcs": 0o706204,
    "drsf": 0o706101,
    "drsn": 0o706201,
    "drcf": 0o706102,
    "drlcrd": 0o706006,
    "drlcwr": 0o706046,
    "drlblk": 0o706106,
    "drcont": 0o706204,
    "drsok": 0o706201,
    "dbcf": 0o707101,
    "dbrd": 0o707112,
    "dbld": 0o707104,
    "dbsf": 0o707121,
    "dbrs": 0o707132,
    "dblw": 0o707124,
    "dbcs": 0o707141,
    "dblm": 0o707142,
    "dbls": 0o707144,
    "mmdf": 0o707501,
    "mmef": 0o707541,
    "mmrd": 0o707512,
    "mmwr": 0o707504,
    "mmbf": 0o707601,
    "mmrs": 0o707612,
    "mmlc": 0o707604,
    "mmse": 0o707644,
    "iton": 0o703201,
    "tts": 0o703301,
    "skp7": 0o703341,
    "caf": 0o703302,
    "sem": 0o707701,
    "eem": 0o707702,
    "emir": 0o707742,
    "lem": 0o707704,
    "iot": 0o700000,
    "nop": 0o740000,
    "stl": 0o744002,
    "rcl": 0o744010,
    "rcr": 0o744020,
    "clc": 0o750001,
    "las": 0o750004,
    "glk": 0o750010,
    "opr": 0o740000,
    "sma": 0o740100,
    "sza": 0o740200,
    "snl": 0o740400,
    "skp": 0o741000,
    "spa": 0o741100,
    "sna": 0o741200,
    "szl": 0o741400,
    "ral": 0o740010,
    "rar": 0o740020,
    "rtwo": 0o742000,
    "rtl": 0o742010,
    "rtr": 0o742020,
    "llk": 0o660000,
    "clq": 0o650000,
    "lsn": 0o644000,
    "oacq": 0o642000,
    "ecla": 0o641000,
    "cmq": 0o640004,
    "omq": 0o640002,
    "osc": 0o640001,
    "cla": 0o750000,
    "cll": 0o744000,
    "cml": 0o740002,
    "cma": 0o740001,
    "oas": 0o740004,
    "hlt": 0o740040,
    "i": 0o020000,
}


def number(tok):
    if tok.endswith("."):
        return int(tok[:-1], 10)
    return int(tok, 8)


def assemble(text):
    syms = {}
    for pas in (1, 2):
        loc = 0
        start = None
        words = {}
        for lineno, raw in enumerate(text.splitlines(), 1):
            line = raw.split("/", 1)[0].strip()
            if not line:
                continue

            def value(term):
                total = 0
                for sign, part in re.findall(r"([+-]?)([^+-]+)", term):
                    part = part.strip().lower()
                    if part == ".":
                        v = loc
                    elif re.fullmatch(r"[0-9]+\.?", part):
                        v = number(part)
                    elif part in syms:
                        v = syms[part]
                    elif part in PERM:
                        v = PERM[part]
                    elif pas == 1:
                        v = 0
                    else:
                        raise SystemExit(f"line {lineno}: undefined {part!r}")
                    total = total - v if sign == "-" else total + v
                return total & 0o777777

            while True:
                m = re.match(r"([A-Za-z][A-Za-z0-9]*)\s*[,:]\s*", line)
                if not m:
                    break
                name = m.group(1).lower()
                if pas == 1:
                    if name in syms:
                        raise SystemExit(f"line {lineno}: duplicate {name}")
                    syms[name] = loc
                line = line[m.end():]
            if not line:
                continue
            if line.startswith("*"):
                loc = value(line[1:].strip()) & 0o77777
                continue
            m = re.match(r"([A-Za-z][A-Za-z0-9]*)\s*=\s*(.+)", line)
            if m:
                syms[m.group(1).lower()] = value(m.group(2))
                continue
            if line.lower().startswith("start "):
                start = value(line[6:].strip())
                continue
            word = 0
            for term in line.split():
                word |= value(term)
            words[loc] = word & 0o777777
            loc = (loc + 1) & 0o77777
    return words, (start or 0), syms


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    words, start, _ = assemble(open(argv[1]).read())
    with open(argv[2], "w") as out:
        for addr in sorted(words):
            out.write(f"{addr:06o} {words[addr]:06o}\n")
        out.write(f"start {start:06o}\n")
    if len(argv) > 3:
        with open(argv[3], "w") as out:
            for addr in sorted(words):
                out.write(f"dep {addr:o} {words[addr]:o}\n")
            out.write(f"dep pc {start:o}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
