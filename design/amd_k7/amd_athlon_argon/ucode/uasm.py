#!/usr/bin/env python3
"""Assembler of the microcode: ucode/k7.uc to src/k7_urom.sv.

usage: uasm.py [--check]      --check: only compare with the file that is there

One word per line:   [label:] operation | operation | operation ; sequence
Operation:           name[.size][?cc][/flags] operands            the place in the line is the place of the MacroOp; `-` leaves one empty
  size               o operand, v operand but not a byte, b w d, a address, s stack pointer; without: v
  ?cc                condition: a number, `rep` or `opc`
  /flags             groups that are written: c, z (S, Z, A, P), o
  operands           destination, A, B, C (FORMS).   REG RM OPR AH CRN, AX to DI, T0 to T12, ER, EF, DF; `_` for none
                     #constant: IMM IMZ IMB LVL IMM2 NEXT VEC K PS MS LOG SRX+x SRM+x CRN DRN ERR EFM IOM RFM, a number from -128 to
                     127, one with the size of the operand as unit (-2v), the name of a special register, of a check or an exception, also +n
                     [OP] [OP+PS]: the instruction's operand; [SEG:C+IDX*n+disp]a: SEG is ES to GS, DSO (DS or prefix), FLAT, STK, IO;
                     n is 1 2 4 8 or o; the size of the address follows: a s k d
  load, loadw        T, memory: the rest of the register is 0; loadw needs the right to write
  store              memory, register or constant
  lea                register, memory
  push               register or constant
  An operation with memory in place of A or B loads it first.   exc=NAME: raises an exception
Sequence:            nothing: the next line     goto LABEL     end     if MODE LABEL (d32 a32 s32 pe byte slow three, ! for not)
                     call LABEL     ret     move: the number is the EIP from now on
                     test LABEL: if the test is true      count LABEL: load the counter, there if it is 0     loop LABEL [else LABEL]: count and go back;
                     after the last time go on, or end
                     flags: ser after drain done multi o16 o32 tss halt    dec=N    k=NUMBER
`entry NAME [r|m|b]` begins an instruction: the entry point of k7_mectl.sv without or with memory operand (or prefix), or both.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PKG = re.sub(r"//.*", "", (ROOT / "src/k7_pkg.sv").read_text())


def enum(name):
    body = re.search(r"typedef enum [^{;]*\{([^}]*)\}\s*%s\s*;" % name, PKG).group(1)
    return {n.strip().split("=")[0].strip(): i for i, n in enumerate(x for x in body.split(",") if x.strip())}


def number(text):
    m = re.match(r"\d*'([hdb])([0-9a-fA-F_]+)$", text)
    return int(m.group(2), {"h": 16, "d": 10, "b": 2}[m.group(1)]) if m else int(text)


CONST = {n: v for n, v in re.findall(r"\b([RSUG]_\w+)\s*=\s*(\d*'[hd]\w+)", PKG)}
CONST = {n: number(v) for n, v in CONST.items()}
ENUMS = {n: enum(n) for n in ("iop_t", "exc_t", "usz_t", "ucon_t", "umem_t", "ucc_t", "useq_t", "umode_t")}
WIDTH = {"iop_t": 7, "exc_t": 5, "usz_t": 3, "ucon_t": 5, "umem_t": 2, "ucc_t": 2, "useq_t": 4, "umode_t": 5, "ureg_t": 6}


def fields(name):
    body = re.search(r"typedef struct packed \{([^}]*)\}\s*%s\s*;" % name, PKG).group(1)
    out = []
    for kind, bits, names in re.findall(r"(\w+)\s*(?:\[(\d+):0\])?\s*([\w, ]+);", body):
        for n in names.split(","):
            out.append((n.strip(), int(bits) + 1 if bits else WIDTH.get(kind, 1)))
    return out


UOP, CTL = fields("uop_t"), fields("uctl_t")


def pack(layout, values):
    x = 0
    for name, bits in layout:
        v = values.pop(name, 0)
        assert 0 <= v < 1 << bits, (name, v)
        x = x << bits | v
    assert not values, values
    return x


SIZES = {"o": "Z_O", "v": "Z_V", "b": "Z_B", "w": "Z_W", "d": "Z_D", "a": "Z_A", "s": "Z_S", "k": "Z_K"}
SEGS = ["ES", "CS", "SS", "DS", "FS", "GS", "FLAT", "STK", "DSO"]
REGS = {n: i for i, n in enumerate("AX CX DX BX SP BP SI DI".split())}
REGS |= {"T%d" % i: 8 + i for i in range(13)}
REGS |= {"ER": CONST["R_ER"], "EF": CONST["R_EF"], "DF": CONST["R_DF"], "_": CONST["U_NONE"]}
REGS |= {n: CONST["U_" + n] for n in "REG RM OPR AH CRN".split()}
GROUPS = {"o": 4, "z": 2, "c": 1}
# Flags that an operation reads
READS = {"ADC": "c", "RCL": "oc", "RCR": "oc", "SBB": "c", "SETZ": "z", "BSF": "z", "BSR": "z", "RDF": "ozc", "DAA": "zc", "DAS": "zc", "AAA": "z", "AAS": "z", "JCX": "z",
         "SHLD": "ozc", "SHRD": "ozc"}
# Operands: destination, sources A, B, C, a constant beside B
FORMS = {"": "NONE TSTF", "db": "MOV MOVZX MOVSX SIGN BSWAP RDF BTO DFS RSR", "ab": "CMP TEST BT TSTS TSTA", "a": "CTR", "b": "SETZ WRF JMPR JCCR JMPF",
         "i": "JMP TRPF", "ai": "JCX", "abi": "TRPS", "bi": "WSR", "da": "INC DEC NOT NEG DAA DAS AAA AAS", "dabi": "STEP RCL RCR", "d": "MULR",
         "dabc": "SEL DIV IDIV MUL IMUL", "dabci": "SHLD SHRD PROT"}
ALIAS = {"LOAD": "MOV", "LOADW": "MOV", "LOADL": "MOV", "STORE": "MOV", "STOREL": "MOV", "PUSH": "MOV", "NOP": "NONE", "RESUME": "JMPF"}


class Error(Exception):
    pass


def cc_reads(cc):
    return ["o", "c", "z", "zc", "z", "z", "zo", "zo"][cc >> 1]


def constant(text, u):
    if "C_" + text in ENUMS["ucon_t"]:
        return ENUMS["ucon_t"]["C_" + text]
    if re.fullmatch(r"-?\d+v", text):
        u["k8"] = int(text[:-1]) & 255
        return ENUMS["ucon_t"]["C_KS"]
    name, _, more = text.partition("+")
    if name in ("SRX", "SRM", "EFM"):
        constant(more, u)
        return ENUMS["ucon_t"]["C_" + name]
    v = CONST["S_" + name] if "S_" + name in CONST else CONST["G_" + name] if "G_" + name in CONST else \
        ENUMS["exc_t"]["X_" + name] if "X_" + name in ENUMS["exc_t"] else int(name, 0)
    v += int(more or 0)
    if not -128 <= v < 128 or u.get("k8", v & 255) != v & 255:
        raise Error("constant " + text)
    u["k8"] = v & 255
    return ENUMS["ucon_t"]["C_K8"]


def memory(text, u):
    m = re.fullmatch(r"\[OP(?:\+(\w+))?\]", text)
    if m:
        u["mem"] = ENUMS["umem_t"]["M_OP"]
        if m.group(1):
            u["kd"] = constant(m.group(1), u)
        return
    m = re.fullmatch(r"\[(\w+):(\w+)(?:\+(\w+)\*([1248o]))?(?:([+-]\w+))?\]([asdk])", text)
    if not m:
        raise Error("address " + text)
    seg, base, idx, scale, disp, asz = m.groups()
    u["mem"] = ENUMS["umem_t"]["M_IO" if seg == "IO" else "M_EXP"]
    u["seg"] = 6 if seg == "IO" else SEGS.index(seg)
    u["c"] = REGS[base]
    if idx:
        u["idx"] = REGS[idx]
        u["scale"] = 4 if scale == "o" else {"1": 0, "2": 1, "4": 2, "8": 3}[scale]
    if disp:
        u["kd"] = constant(disp.lstrip("+"), u)
    u["asz"] = ENUMS["usz_t"][SIZES[asz]]


def operation(text):
    text = text.strip()
    none = CONST["U_NONE"]
    u = {"d": none, "a": none, "b": none, "c": none, "idx": none}
    if text in ("", "-"):
        return pack(UOP, u)
    m = re.search(r"\s*exc=(\w+)", text)
    if m:
        u["exc"] = ENUMS["exc_t"]["X_" + m.group(1)]
        text = text[:m.start()] + text[m.end():]
    m = re.fullmatch(r"(\w+)(?:\.([ovbwdask]))?(?:\?(\w+))?(?:/([ozc]+))?\s*(.*)", text)
    if not m:
        raise Error(text)
    name, size, cc, flags, rest = m.groups()
    name = name.upper()
    op = ALIAS.get(name, name)
    u["v"] = 1
    u["op"] = ENUMS["iop_t"]["I_" + op]
    u["sz"] = u["msz"] = ENUMS["usz_t"][SIZES[size or "v"]]
    ops = [x.strip() for x in rest.split(",")] if rest else []
    reads = READS.get(op, "")
    if cc == "rep":
        u["ccs"], reads = ENUMS["ucc_t"]["Y_REP"], reads + "z"
    elif cc == "opc":
        u["ccs"], reads = ENUMS["ucc_t"]["Y_OPC"], reads + "z"
    elif cc:
        u["cc"] = int(cc)
        if op in ("CMOV", "SET", "JCC", "JCCR", "TSTF", "TRPF"):
            reads += cc_reads(int(cc))
    u["fr"] = sum(GROUPS[g] for g in set(reads))
    u["fw"] = sum(GROUPS[g] for g in flags or "")

    def source(slot, x):
        if x.startswith("["):
            memory(x, u)
            u["ld"], u["m" + slot] = 1, 1
        elif x.startswith("#"):
            if slot != "b":
                raise Error("constant as " + slot)
            u["kb"] = constant(x[1:], u)
        else:
            u[slot] = REGS[x]
    u["lock"] = int(name in ("LOADL", "STOREL"))  # with LOCK: a load that begins the lock, the store that ends it
    if name in ("LOAD", "LOADW", "LOADL"):
        u["wchk"] = int(name == "LOADW")
        u["d"] = REGS[ops[0]]
        memory(ops[1], u)
        u["ld"] = u["mb"] = 1
        u["sz"] = ENUMS["usz_t"]["Z_D"]         # the rest of the register is 0 without the IEU
    elif name in ("STORE", "STOREL"):
        memory(ops[0], u)
        u["st"] = 1
        source("b", ops[1])
    elif name == "PUSH":
        u["push"] = 1
        source("b", ops[0])
    elif name == "LEA":
        u["d"] = REGS[ops[0]]
        memory(ops[1], u)
    else:
        form = next((f for f, names in FORMS.items() if op in names.split()), "dab")
        if len(ops) != len(form):
            raise Error("operands: %s" % form)
        for slot, x in zip(form, ops):
            if slot == "d":
                u["d"] = REGS[x]
            elif slot == "i":                   # a constant beside B
                u["kb"] = constant(x.lstrip("#"), u)
            elif x != "_":
                source(slot, x)
        # The bits of a partial register that stay come from A
        if op in ("MOV", "MOVZX", "MOVSX", "SIGN", "BSWAP", "SET", "RDF") and u["d"] != none and size != "d" and u["a"] == none:
            u["a"] = u["d"]
        if name in ("RESUME", "JCCR"):          # the limit is left to the fetch
            u["ssz"] = 1
        if op in ("RSR", "WSR", "DFS"):
            u["sz"] = ENUMS["usz_t"]["Z_D"]
    return pack(UOP, u)


# Where k7_useq.sv starts exceptions and events
EVENTS = {"exception": 2047, "interrupt": 2046, "smi": 2045, "init": 2044, "stop": 2043, "shutdown": 2042, "halt": 2041}


def assemble(text):
    mectl = re.sub(r"//.*", "", (ROOT / "src/k7_mectl.sv").read_text())
    names = [x.strip() for x in re.search(r"typedef enum logic \[7:0\] \{([^}]*)\} entry_t", mectl).group(1).split(",")]
    words, labels, first, pending = [], {}, {}, []
    for n, line in enumerate(text.splitlines(), 1):
        code = line.split("//")[0].strip()
        if not code:
            continue
        m = re.fullmatch(r"entry (\w+) ([rmb])", code)
        if m:
            e = names.index("V_" + m.group(1))
            pending += [e + 256 * k for k in {"r": [0], "m": [1], "b": [0, 1]}[m.group(2)]]
            continue
        m = re.match(r"(\w+):\s*", code)
        if m:
            pending.append(m.group(1))
            code = code[m.end():]
        ops, _, seq = code.partition(";")
        words.append((n, ops, seq.split(), code))
        first[len(words) - 1] = pending
        pending = []
    assert not pending
    # Places: an entry point or the start of an event where it must be, the rest from 512 on
    place, extra, free = {}, {}, iter(range(512, 2041))
    for i in range(len(words)):
        fixed = [x for x in first[i] if isinstance(x, int)] + [EVENTS[x] for x in first[i] if x in EVENTS]
        place[i] = fixed[0] if fixed else next(free)
        extra[i] = fixed[1:]
        for x in first[i]:
            if isinstance(x, str):
                labels[x] = i
    rom, source = {}, {}
    for i, (n, ops, seq, code) in enumerate(words):
        try:
            u = [operation(x) for x in (ops.split("|") + ["", ""])[:3]] if ops.strip() else [operation("")] * 3
            if any(re.match(r"\s*rsr\b", x) for x in ops.split("|")[1:]):
                raise Error("only pipe 0 reads special registers")
            c, jumps = {}, True
            c["next"] = place.get(i + 1, 0)
            k = 0
            while k < len(seq):
                x = seq[k]
                k += 1
                if x in ("ser", "after", "drain", "done", "multi", "o16", "o32", "tss", "halt"):
                    c[x] = 1
                elif x.startswith("dec="):
                    c["dec"] = int(x[4:])
                elif x.startswith("k="):
                    c["k"] = int(x[2:], 0) & 0xFFFFFFFF
                elif x == "goto":
                    c["next"] = place[labels[seq[k]]]
                    k += 1
                elif x == "call":
                    c["q"], c["alt"] = ENUMS["useq_t"]["Q_CALL"], place[labels[seq[k]]]
                    k += 1
                elif x in ("ret", "move"):
                    c["q"] = ENUMS["useq_t"]["Q_" + x.upper()]
                    if x == "ret":
                        c["next"] = 0
                elif x == "end":
                    c["q"] = ENUMS["useq_t"]["Q_END"]
                    c["next"] = 0
                elif x == "if":
                    c["q"] = ENUMS["useq_t"]["Q_MODE"]
                    c["not_"] = int(seq[k][0] == "!")
                    c["n"] = ENUMS["umode_t"]["N_" + seq[k].lstrip("!").upper()]
                    c["alt"] = place[labels[seq[k + 1]]]
                    k += 2
                elif x in ("test", "count", "loop"):
                    c["q"] = ENUMS["useq_t"]["Q_" + x.upper()]
                    c["alt"] = place[labels[seq[k]]]
                    k += 1
                    if x == "loop":
                        c.setdefault("dec", 1)
                        c["next"] = 0
                        if seq[k:k + 1] == ["else"]:
                            c["next"] = place[labels[seq[k + 1]]]
                            k += 2
                else:
                    raise Error("sequence " + x)
            word = pack(CTL, c)
            for x in reversed(u):               # place 2 is at the top of the array
                word = word << sum(b for _, b in UOP) | x
        except (Error, KeyError, ValueError, IndexError) as e:
            sys.exit("k7.uc:%d: %s: %r" % (n, code, e))
        for p in [place[i]] + extra[i]:
            assert p not in rom, "k7.uc:%d: address %d is used twice" % (n, p)
            rom[p], source[p] = word, code
    return rom, source, labels, place


def listing(rom, source):
    bits = sum(b for _, b in CTL) + 3 * sum(b for _, b in UOP)
    out = ["// Made by ucode/uasm.py from ucode/k7.uc. Do not edit.", "//",
           "// The microcode ROM: %d of 2048 words of %d bits. Addresses without a word raise #UD." % (len(rom), bits),
           "module k7_urom", "    import k7_pkg::*;", "(", "    input  logic       clk,", "    input  logic [10:0] a,",
           "    output uword_t     q", ");", "    always_ff @(posedge clk)", "        unique case (a)"]
    for p in sorted(rom):
        out.append("            // %s" % " ".join(source[p].split()))
        out.append("            11'd%d: q <= %d'h%x;" % (p, bits, rom[p]))
    u = [operation("nop exc=UD"), operation(""), operation("")]
    word = pack(CTL, {"q": ENUMS["useq_t"]["Q_END"]})
    for x in reversed(u):
        word = word << sum(b for _, b in UOP) | x
    out += ["            default: q <= %d'h%x;" % (bits, word), "        endcase", "endmodule", ""]
    return "\n".join(out)


if __name__ == "__main__":
    rom_, source_, _, _ = assemble((ROOT / "ucode/k7.uc").read_text())
    text_ = listing(rom_, source_)
    target = ROOT / "src/k7_urom.sv"
    if "--check" in sys.argv:
        if target.read_text() != text_:
            sys.exit("FAIL: src/k7_urom.sv is not what ucode/k7.uc gives")
        print("PASS: microcode, %d words" % len(rom_))
    else:
        target.write_text(text_)
        print("%d words" % len(rom_))
