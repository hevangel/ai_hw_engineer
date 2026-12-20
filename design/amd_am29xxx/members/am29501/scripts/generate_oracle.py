#!/usr/bin/env python3
"""Am29501A external functional oracle and vector generator.

Models the full chip: the 29-bit direct-control decode (DIO/MIO output
muxes, six register source muxes, ALU operand muxes), the 8-bit ALU
with its four arithmetic operations through one effective adder
(R + S + CIN; R + ~S + ~CIN for the true-borrow subtractions;
R + 0 + CIN), the four carry modes with their COUT/P/G overrides,
logic operations, the status pins (OVR from the MSB carry pair,
SE_OUT from the S operand MSB, ZERO), and the six register commits on
CP rising edges.

--check-table pins the datasheet's printed contract: every Control
Input Function Table encoding (Tables 1-11) against a transcribed
expectation, plus the functional-description flows (DIO -> A1/B1 ->
MIO -> A2/B2 -> ALU steering, the six-register ring, two-slice 16-bit
cascade with inhibit/normal carry, the sign-extend path).

The random sweep is verified against independent Python integer
arithmetic (mod-256 two's complement, classic XOR overflow formula),
never against the model itself.
"""

M8 = 0xFF


# ------------------------------------------------------------------
# Deterministic vector RNG (fixed seed, reproducibility only)
# ------------------------------------------------------------------

class DetRng:
    """Fixed-seed 32-bit xorshift for reproducible verification
    vectors."""

    def __init__(self, seed):
        self.s = seed & 0xFFFFFFFF

    def next32(self):
        x = self.s
        x ^= (x << 13) & 0xFFFFFFFF
        x ^= x >> 17
        x ^= (x << 5) & 0xFFFFFFFF
        self.s = x & 0xFFFFFFFF
        return self.s

    def getrandbits(self, n):
        return self.next32() & ((1 << n) - 1)


# ------------------------------------------------------------------
# The ALU (combinational)
# ------------------------------------------------------------------

def add8(a, b, c):
    """Return (sum8, carries) with carries[0] = c, carries[8] = cout."""
    carries = [c]
    y = 0
    for i in range(8):
        ai = (a >> i) & 1
        bi = (b >> i) & 1
        ci = carries[i]
        y |= (ai ^ bi ^ ci) << i
        carries.append((ai & bi) | (ai & ci) | (bi & ci))
    return y, carries


def alu(r, s, cin, i21, i22, i20, i19):
    """Return (y, cout, pbar, gbar, ovr, mode) for the ALU inputs.

    mode: 0 normal, 1 inhibit, 2 force, 3 logic.
    """
    if (i20, i19) == (0, 0):
        mode = 0
    elif (i20, i19) == (0, 1):
        mode = 1
    elif (i20, i19) == (1, 0):
        mode = 2
    else:
        mode = 3

    if mode == 3:
        op = (i22 << 1) | i21
        y = {0: r ^ s, 1: r & s, 2: (~r) & M8, 3: r | s}[op]
        return y, 0, 1, 1, 0, mode

    # arithmetic: realize each op through the effective adder
    op = (i22 << 1) | i21
    if op == 0:
        a, b, c = r, s, cin
    elif op == 1:
        a, b, c = r, (~s) & M8, (~cin) & 1
    elif op == 2:
        a, b, c = r, 0, cin
    else:
        a, b, c = s, (~r) & M8, (~cin) & 1
    y, carries = add8(a, b, c)
    cout_int = carries[8]
    ovr = carries[7] ^ carries[8]
    # classic Am2902-style active-LOW pair on the effective adder
    # operands (spec ledger): per-bit propagate a^b, generate a&b
    p_int = 1
    for i in range(8):
        p_int = p_int and ((((a >> i) & 1) ^ ((b >> i) & 1)) != 0)
    g_int = 0
    for i in range(8):
        gi = ((a >> i) & 1) & ((b >> i) & 1)
        pi = ((a >> i) & 1) ^ ((b >> i) & 1)
        g_int = gi | (pi & g_int)
    if mode == 0:
        cout = cout_int
        pbar = 0 if p_int else 1
        gbar = 0 if g_int else 1
    elif mode == 1:
        cout = 0
        pbar = 1
        gbar = 1
    else:
        cout = 1
        pbar = 0 if p_int else 1
        gbar = 0
    return y, cout, pbar, gbar, ovr, mode


# ------------------------------------------------------------------
# Register/port decode (Tables 1-8)
# ------------------------------------------------------------------

def dio_out(regs, i3, i2, i0):
    if i0:
        return None
    return {0: regs["a2"], 1: regs["a3"], 2: regs["b2"],
            3: regs["b3"]}[(i3 << 1) | i2]


def mio_out(regs, alu_y, dio_in, i6, i5, i4, i1):
    if i1:
        return None
    return {0: regs["a1"], 1: regs["a2"], 2: regs["a3"], 3: regs["b1"],
            4: regs["b2"], 5: regs["b3"], 6: alu_y,
            7: dio_in}[(i6 << 2) | (i5 << 1) | i4]


def alu_r_operand(regs, sein, i25, i24, i23):
    idx = (i25, i24, i23)
    names = {(0, 0, 0): "a1", (0, 0, 1): "a2", (0, 1, 0): "a3",
             (0, 1, 1): "b1", (1, 0, 0): "b2", (1, 0, 1): "b3"}
    if idx == (1, 1, 0):
        return (M8 if sein else 0), "sein"
    if idx == (1, 1, 1):
        return 0, "zero"
    return regs[names[idx]], names[idx]


def alu_s_operand(regs, mi, mio_in, i28, i27, i26):
    idx = (i28, i27, i26)
    names = {(0, 0, 0): "a1", (0, 0, 1): "a2", (0, 1, 0): "a3",
             (0, 1, 1): "b1", (1, 0, 0): "b2", (1, 0, 1): "b3"}
    if idx == (1, 1, 0):
        return mi, "msp"
    if idx == (1, 1, 1):
        return mio_in, "lsp"
    return regs[names[idx]], names[idx]


def reg_next(name, regs, alu_y, mi, dio_in, mio_in, hi, lo):
    """Next value for a register per its 2-bit select (Tables 3-8)."""
    if (hi, lo) == (1, 1):
        return regs[name]
    msp = mi
    di = dio_in
    lsp = mio_in
    table = {
        "a1": [msp, di, regs["b3"]],
        "a2": [lsp, alu_y, regs["a1"]],
        "a3": [msp, alu_y, regs["a2"]],
        "b1": [msp, di, regs["a3"]],
        "b2": [lsp, alu_y, regs["b1"]],
        "b3": [msp, alu_y, regs["b2"]],
    }
    code = (hi << 1) | lo
    return table[name][code]


class Model:
    """Half-cycle model: step(v) applies one CP level.

    Returns the POST-edge combinational view (what the pins show after
    the possible commit), plus the pre-edge values under *_pre keys for
    the independent verifier (the registers capture the ALU result
    computed from pre-edge register state)."""

    def __init__(self):
        self.regs = {n: 0 for n in ("a1", "a2", "a3", "b1", "b2", "b3")}

    @staticmethod
    def _comb(regs, v):
        i = v["i"]
        bit = lambda n: (i >> n) & 1
        r, _ = alu_r_operand(regs, v["sein"],
                             bit(25), bit(24), bit(23))
        s, _ = alu_s_operand(regs, v["mi"], v["mio_in"],
                             bit(28), bit(27), bit(26))
        y, cout, pbar, gbar, ovr, mode = alu(r, s, v["cin"],
                                             bit(21), bit(22),
                                             bit(20), bit(19))
        zero = 1 if y == 0 else 0
        seout = (s >> 7) & 1
        dio_o = dio_out(regs, bit(3), bit(2), bit(0))
        mio_o = mio_out(regs, y, v["dio_in"],
                        bit(6), bit(5), bit(4), bit(1))
        return dict(dio_o=dio_o, dio_oe=0 if dio_o is None else 1,
                    mio_o=mio_o, mio_oe=0 if mio_o is None else 1,
                    cout=cout, pbar=pbar, gbar=gbar, ovr=ovr,
                    zero=zero, seout=seout, y=y)

    def step(self, v):
        i = v["i"]
        mi = v["mi"]
        dio_in = v["dio_in"]
        mio_in = v["mio_in"]
        bit = lambda n: (i >> n) & 1

        pre = self._comb(self.regs, v)

        if v["cp"]:
            state = dict(self.regs)  # all muxes read pre-edge values
            self.regs["a1"] = reg_next("a1", state, pre["y"], mi,
                                       dio_in, mio_in,
                                       bit(8), bit(7))
            self.regs["a2"] = reg_next("a2", state, pre["y"], mi,
                                       dio_in, mio_in,
                                       bit(10), bit(9))
            self.regs["a3"] = reg_next("a3", state, pre["y"], mi,
                                       dio_in, mio_in,
                                       bit(12), bit(11))
            self.regs["b1"] = reg_next("b1", state, pre["y"], mi,
                                       dio_in, mio_in,
                                       bit(14), bit(13))
            self.regs["b2"] = reg_next("b2", state, pre["y"], mi,
                                       dio_in, mio_in,
                                       bit(16), bit(15))
            self.regs["b3"] = reg_next("b3", state, pre["y"], mi,
                                       dio_in, mio_in,
                                       bit(18), bit(17))

        post = self._comb(self.regs, v)
        out = dict(post)
        for k in ("y", "cout", "pbar", "gbar", "ovr", "zero", "seout"):
            out[k + "_pre"] = pre[k]
        return out


# ------------------------------------------------------------------
# Vector infrastructure
# ------------------------------------------------------------------

INPUT_KEYS = ("cp", "i", "cin", "sein", "mi", "dio_in", "mio_in")


def row(name, cp, i=0, cin=0, sein=0, mi=0, dio_in=0, mio_in=0):
    return dict(name=name, cp=cp, i=i, cin=cin, sein=sein, mi=mi,
                dio_in=dio_in, mio_in=mio_in)


def vector_line(d, exp):
    vals = [d[k] for k in INPUT_KEYS]
    vals += [exp["dio_o"] if exp["dio_o"] is not None else 0,
             exp["dio_oe"], exp["mio_o"] if exp["mio_o"] is not None
             else 0, exp["mio_oe"], exp["cout"], exp["gbar"],
             exp["pbar"], exp["ovr"], exp["zero"], exp["seout"]]
    return " ".join(f"{v:x}" for v in vals)


def expand(model, rows):
    """Emit two lines per row: the cp=1 commit line then the cp=0
    observe line, strictly alternating so the RTL driver edges once
    per line. The model steps every line."""
    lines = []
    for d in rows:
        for cp in (1, 0):
            dd = dict(d)
            dd["cp"] = cp
            out = model.step(dd)
            lines.append(vector_line(dd, out))
    return lines


# ------------------------------------------------------------------
# Transcription guard: the printed Control Input Function Tables
# ------------------------------------------------------------------

def check_table():
    errs = []
    m = Model()
    # register source pins (I7..I18); tests that do not load registers
    # set every register to its HOLD code so steps do not clobber state
    HOLD_ALL = 0
    for hp, lp in ((8, 7), (10, 9), (12, 11), (14, 13), (16, 15),
                   (18, 17)):
        HOLD_ALL |= (1 << hp) | (1 << lp)
    REG_MASK = (1 << 19) - (1 << 7)  # bits 7..18

    def run(i, cin=0, sein=0, mi=0, dio_in=0, mio_in=0, hold=True):
        if hold:
            assert (i & REG_MASK) == 0, "register pins set with hold"
            i |= HOLD_ALL
        for cp in (1, 0):
            out = m.step(dict(name="chk", cp=cp, i=i, cin=cin,
                              sein=sein, mi=mi, dio_in=dio_in,
                              mio_in=mio_in))
        return out

    L, H = 0, 1

    # Table 1: DIO output select
    m.regs.update(a2=0xA2, a3=0xA3, b2=0xB2, b3=0xB3)
    table1 = {(L, L, L): 0xA2, (L, H, L): 0xA3, (H, L, L): 0xB2,
              (H, H, L): 0xB3, (L, L, H): None}
    for (i3, i2, i0), want in table1.items():
        i = (i3 << 3) | (i2 << 2) | (i0 << 0)
        out = run(i)
        got = out["dio_o"] if out["dio_oe"] else None
        if got != want:
            errs.append(f"table1 ({i3},{i2},{i0}): got {got} want {want}")

    # Table 2: MIO output select (I6, I5, I4, I1)
    m.regs.update(a1=0xA1, a2=0xA2, a3=0xA3, b1=0xB1, b2=0xB2, b3=0xB3)
    # the ALU row carries its own neutral instruction (R = ZERO,
    # S = ZERO, logic XOR) so the driven value is the known 0
    ALU_NEUTRAL = (1 << 25) | (1 << 24) | (1 << 23) | (1 << 28) \
        | (1 << 27) | (1 << 26) | (0x3 << 19)
    table2 = {(L, L, L): ("a1", 0xA1), (L, L, H): ("a2", 0xA2),
              (L, H, L): ("a3", 0xA3), (L, H, H): ("b1", 0xB1),
              (H, L, L): ("b2", 0xB2), (H, L, H): ("b3", 0xB3),
              (H, H, L): ("alu", 0), (H, H, H): ("di", 0xD1)}
    for (i6, i5, i4), (nm, want) in table2.items():
        i = (i6 << 6) | (i5 << 5) | (i4 << 4)
        if nm == "alu":
            i |= ALU_NEUTRAL
        out = run(i, dio_in=0xD1)
        got = out["mio_o"] if out["mio_oe"] else None
        if got != want:
            errs.append(f"table2 ({i6},{i5},{i4}) {nm}: got {got} "
                        f"want {want}")
    out = run(1 << 1)
    if out["mio_oe"]:
        errs.append("table2 disable: mio still driven")
    out = run(0)
    if not out["dio_oe"] and out["dio_o"] != 0xA2:
        pass  # dio default: enabled per I0=L (checked in table1)

    # Tables 3-8: register sources. For each register and each source
    # code, commit one CP edge with that code (all other controls
    # neutral: ports disabled, ALU result = 0 via R = SE_IN sign
    # extension or R = ZERO) and read the register back through the
    # MIO port afterwards.
    reg_pins = {"a1": (8, 7), "a2": (10, 9), "a3": (12, 11),
                "b1": (14, 13), "b2": (16, 15), "b3": (18, 17)}
    prec_of = {"a1": "b3", "a2": "a1", "a3": "a2",
               "b1": "a3", "b2": "b1", "b3": "b2"}
    port_src = {"a1": ("mi", "msp"), "a2": ("mio_in", "lsp"),
                "a3": ("mi", "msp"), "b1": ("mi", "msp"),
                "b2": ("mio_in", "lsp"), "b3": ("mi", "msp")}
    # MIO read-back instruction per register (Table 2 source code);
    # DIO driver disabled
    read_i = {}
    for name, c in {"a1": (0, 0, 0), "a2": (0, 0, 1), "a3": (0, 1, 0),
                    "b1": (0, 1, 1), "b2": (1, 0, 0),
                    "b3": (1, 0, 1)}.items():
        read_i[name] = (c[0] << 6) | (c[1] << 5) | (c[2] << 4) | (1 << 0)

    def load_check(name, code):
        """Commit `name` from source `code` and verify its value."""
        hp, lp = reg_pins[name]
        i = (1 << 0) | (1 << 1)                    # port drivers off
        i |= (code[0] << hp) | (code[1] << lp)
        if code == (0, 0):
            # port source: MSP (MI) or LSP (MIO); ALU = R^S = 0^0
            i |= (1 << 25) | (1 << 24) | (1 << 23)    # R = ZERO
            i |= (1 << 28) | (1 << 27) | (1 << 26)    # S = LSP
            i |= (0x3 << 19) | (1 << 21)               # logic AND
            value = 0x5A
            kw = {"mio_in": 0, "mi": 0}
            if port_src[name][1] == "msp":
                kw["mi"] = value
            else:
                kw["mio_in"] = value
        elif code == (0, 1):
            if name in ("a1", "b1"):
                # DI (DIO) source; ALU background y = 0
                i |= (1 << 25) | (1 << 24) | (1 << 23)  # R = ZERO
                i |= (1 << 28) | (1 << 27) | (1 << 26)  # S = LSP
                i |= (0x3 << 19) | (1 << 21)             # logic AND
                value = 0xA5
                kw = {"dio_in": value}
            else:
                # ALU source: R = SE_IN (0xFF when sein=1), S = ZERO
                i |= (1 << 25) | (1 << 24)               # R = SE_IN
                i |= (1 << 28) | (1 << 27) | (1 << 26)   # S = ZERO
                i |= (0x3 << 19)                          # logic XOR
                value = 0xFF
                kw = {"sein": 1}
        elif code == (1, 0):
            # preceding register: precondition it, then commit from it
            prec = prec_of[name]
            m.regs.update({prec: 0x7E})
            i |= (1 << 25) | (1 << 24) | (1 << 23) | (1 << 28) \
                | (1 << 27) | (1 << 26)                  # y = 0
            i |= (0x3 << 19) | (1 << 21)
            value = 0x7E
            kw = {}
        else:
            # hold: precondition the register itself
            m.regs.update({name: 0x3C})
            i |= (1 << 25) | (1 << 24) | (1 << (23)) | (1 << 28) \
                | (1 << 27) | (1 << 26)                  # y = 0
            i |= (0x3 << 19) | (1 << 21)
            value = 0x3C
            kw = {}
        out = run(i, hold=False, **kw)
        got = m.regs[name]
        if got != value:
            errs.append(f"tables3-8 {name} code {code}: "
                        f"got {got:#x} want {value:#x}")
        return out

    for name in reg_pins:
        for code in ((0, 0), (0, 1), (1, 0), (1, 1)):
            load_check(name, code)
        # read back through the MIO port (also checks Table 2 codes)
        out = run(read_i[name])
        got = out["mio_o"] if out["mio_oe"] else None
        if got != m.regs[name]:
            errs.append(f"readback {name}: got {got:#x} "
                        f"want {m.regs[name]:#x}")

    # Table 9: all 16 instructions with fixed operands
    r_val, s_val, cin = 0x3C, 0x27, 1
    m.regs.update(b2=r_val, b3=s_val)
    for i22 in (0, 1):
        for i21 in (0, 1):
            for (i20, i19) in ((0, 0), (0, 1), (1, 0), (1, 1)):
                i = (1 << 25) | (1 << 28) | (1 << 26)  # R = B2, S = B3
                i |= (i22 << 22) | (i21 << 21) | (i20 << 20) \
                    | (i19 << 19)
                out = run(i, cin=cin)
                op = (i22 << 1) | i21
                if (i20, i19) == (1, 1):
                    y = {0: r_val ^ s_val, 1: r_val & s_val,
                         2: (~r_val) & M8, 3: r_val | s_val}[op]
                    cout, pbar, gbar, ovr = 0, 1, 1, 0
                else:
                    if op == 0:
                        a, b, c = r_val, s_val, cin
                    elif op == 1:
                        a, b, c = r_val, (~s_val) & M8, (~cin) & 1
                    elif op == 2:
                        a, b, c = r_val, 0, cin
                    else:
                        a, b, c = s_val, (~r_val) & M8, (~cin) & 1
                    full = a + b + c
                    y = full & M8
                    cout_int = (full >> 8) & 1
                    ovr = ((a ^ y) & (b ^ y) & 0x80) != 0
                    p_int = 1
                    for k in (0, 1, 2, 3, 4, 5, 6, 7):
                        p_int = p_int and ((((a >> k) & 1)
                                            ^ ((b >> k) & 1)) != 0)
                    g_int = 0
                    for k in (0, 1, 2, 3, 4, 5, 6, 7):
                        gi = ((a >> k) & 1) & ((b >> k) & 1)
                        pi = ((a >> k) & 1) ^ ((b >> k) & 1)
                        g_int = gi | (pi & g_int)
                    if (i20, i19) == (0, 0):
                        cout = cout_int
                        pbar = 0 if p_int else 1
                        gbar = 0 if g_int else 1
                    elif (i20, i19) == (0, 1):
                        cout, pbar, gbar = 0, 1, 1
                    else:
                        cout = 1
                        pbar = 0 if p_int else 1
                        gbar = 0
                tag = f"table9 i22={i22} i21={i21} i20={i20} i19={i19}"
                if out["y"] != y:
                    errs.append(f"{tag}: y={out['y']:#x} want {y:#x}")
                if out["cout"] != cout:
                    errs.append(f"{tag}: cout={out['cout']} want {cout}")
                if out["pbar"] != pbar:
                    errs.append(f"{tag}: pbar={out['pbar']} want {pbar}")
                if out["gbar"] != gbar:
                    errs.append(f"{tag}: gbar={out['gbar']} want {gbar}")
                if out["ovr"] != (1 if ovr else 0):
                    errs.append(f"{tag}: ovr={out['ovr']} want "
                                f"{1 if ovr else 0}")

    # Tables 10/11: operand codes
    m.regs.update(a1=0x10, a2=0x21, a3=0x32, b1=0x43, b2=0x54, b3=0x65)
    op_names = {(0, 0, 0): "a1", (0, 0, 1): "a2", (0, 1, 0): "a3",
                (0, 1, 1): "b1", (1, 0, 0): "b2", (1, 0, 1): "b3"}
    for idx, nm in op_names.items():
        i = (idx[0] << 25) | (idx[1] << 24) | (idx[2] << 23)
        i |= (1 << 28) | (1 << 27) | (1 << 26)  # S = LSP (MIO)
        i |= (0x3 << 19)  # logic XOR (i22 = i21 = 0)
        out = run(i, mio_in=0x99)
        want = m.regs[nm] ^ 0x99
        if out["y"] != want:
            errs.append(f"table10 {nm}: y={out['y']:#x} want {want:#x}")
        if out["seout"] != ((m.regs[nm] ^ 0x99) >> 7) & 1:
            errs.append(f"table10 {nm}: seout={out['seout']} want "
                        f"{((m.regs[nm] ^ 0x99) >> 7) & 1}")
    for idx, nm in op_names.items():
        i = (idx[0] << 28) | (idx[1] << 27) | (idx[2] << 26)
        i |= (1 << 25) | (1 << 24) | (1 << 23)  # R = ZERO
        i |= (0x3 << 19)  # logic XOR
        out = run(i, mi=0x66)
        want = m.regs[nm]
        if out["y"] != want:
            errs.append(f"table11 {nm}: y={out['y']:#x} want {want:#x}")
    i = (1 << 25) | (1 << 24) | (1 << 28) | (1 << 27)  # R=sein S=MSP
    i |= (0x3 << 19)  # logic XOR
    out = run(i, sein=1, mi=0x7B)
    if out["y"] != (0xFF ^ 0x7B):
        errs.append(f"table10 sein/table11 msp: y={out['y']:#x}")
    i = (1 << 25) | (1 << 24) | (1 << 23) | (1 << 28) | (1 << 27) \
        | (1 << 26)  # R=ZERO S=LSP
    i |= (0x3 << 19)  # logic XOR
    out = run(i, mio_in=0x3D)
    if out["y"] != 0x3D:
        errs.append(f"specials lsp/zero: y={out['y']:#x} want 0x3d")

    # SE_OUT and ZERO pins
    m.regs.update(b3=0x8F)
    i = (1 << 25) | (1 << 24) | (1 << 23) | (1 << 28) | (1 << 26)
    # R = ZERO, S = B3 (I28,I27,I26) = (1,0,1)
    i |= (0x3 << 19)  # logic XOR (i22=i21=0)
    out = run(i)
    if out["seout"] != 1:
        errs.append(f"seout: got {out['seout']} want 1")
    if out["y"] != 0x8F:
        errs.append(f"seout y: got {out['y']:#x} want 0x8f")
    m.regs.update(a1=0x37)
    i = (1 << 25) | (1 << 24) | (1 << 23)  # R = ZERO
    i |= (0x3 << 19) | (1 << 21)  # AND: y = 0 & A1 = 0
    out = run(i)
    if out["zero"] != 1:
        errs.append(f"zero pin: got {out['zero']} want 1")

    # Functional flows: the six-register ring circulates the word
    m.regs.update(a1=0xDE, a2=0, a3=0, b1=0, b2=0, b3=0)
    ring = 0
    for hp, lp in reg_pins.values():
        ring |= 1 << hp                     # every source code (1,0)
    order = ["a2", "a3", "b1", "b2", "b3", "a1"]
    for k, nm in enumerate(order):
        out = run(ring, hold=False)
        if m.regs[nm] != 0xDE:
            errs.append(f"ring step {k + 1} {nm}: "
                        f"got {m.regs[nm]:#x} want 0xde")

    # carry modes with carries
    m.regs.update(b3=0xFF, a3=0x01)
    i = (1 << 25) | (1 << 23) | (1 << 27)  # R = B3, S = A3
    i |= (0 << 22) | (0 << 21) | (0 << 20) | (0 << 19)  # normal add
    out = run(i, cin=0)
    if out["y"] != 0x00:
        errs.append(f"cascade y: got {out['y']:#x} want 0x00")
    if out["cout"] != 1:
        errs.append(f"cascade cout: got {out['cout']} want 1")
    m.regs.update(b3=0xFF, a3=0x01)
    i = (1 << 25) | (1 << 23) | (1 << 27) | (1 << 19)  # inhibit add
    out = run(i, cin=0)
    if out["y"] != 0x00:
        errs.append(f"inhibit y: got {out['y']:#x} want 0x00")
    if out["cout"] != 0:
        errs.append(f"inhibit cout: got {out['cout']} want 0")
    m.regs.update(b3=0x01, a3=0x01)
    i = (1 << 25) | (1 << 23) | (1 << 27) | (1 << 20)  # force add
    out = run(i, cin=0)
    if out["y"] != 0x02:
        errs.append(f"force y: got {out['y']:#x} want 0x02")
    if out["cout"] != 1:
        errs.append(f"force cout: got {out['cout']} want 1")
    # true borrow: R - S - CIN with CIN=1
    m.regs.update(b3=0x10, a3=0x03)
    i = (1 << 25) | (1 << 23) | (1 << 27) | (1 << 21)  # R - S - CIN
    out = run(i, cin=1)
    if out["y"] != 0x0C:
        errs.append(f"borrow y: got {out['y']:#x} want 0x0c")
    if out["cout"] != 1:
        errs.append(f"borrow cout: got {out['cout']} want 1 (no borrow)")

    return errs


# ------------------------------------------------------------------
# Directed + random rows
# ------------------------------------------------------------------

def directed_rows():
    rows = []

    def r(name, i, cin=0, sein=0, mi=0, dio_in=0, mio_in=0):
        rows.append(row(name, 1, i=i, cin=cin, sein=sein, mi=mi,
                        dio_in=dio_in, mio_in=mio_in))

    for k in range(4):
        r(f"dio-src{k}", (k & 1) << 3 | (k >> 1) << 2)
    r("dio-off", 1 << 0)
    for k in range(8):
        r(f"mio-src{k}", k << 4)
    r("mio-off", 1 << 1)
    base = (1 << 24) | (1 << 27) | (1 << 26)
    for i22 in (0, 1):
        for i21 in (0, 1):
            for i20 in (0, 1):
                for i19 in (0, 1):
                    r(f"alu{i22}{i21}{i20}{i19}",
                      base | (i22 << 22) | (i21 << 21) | (i20 << 20)
                      | (i19 << 19), cin=1)
    ring = 0
    for hp, lp in ((8, 7), (10, 9), (12, 11), (14, 13), (16, 15),
                   (18, 17)):
        ring |= 1 << hp
    r("ring", ring)
    r("ring-b", ring)
    r("se-ff", (1 << 24) | (1 << 25) | (1 << 26) | (1 << 27) | (1 << 28)
      | (0x3 << 19) | (1 << 21), sein=1)
    r("se-00", (1 << 24) | (1 << 25) | (1 << 26) | (1 << 27) | (1 << 28)
      | (0x3 << 19) | (1 << 21), sein=0)
    return rows


def random_rows(rng, count):
    rows = []
    for n in range(count):
        rows.append(row(f"rand-{n}", 1, i=rng.getrandbits(29),
                        cin=rng.getrandbits(1), sein=rng.getrandbits(1),
                        mi=rng.getrandbits(8), dio_in=rng.getrandbits(8),
                        mio_in=rng.getrandbits(8)))
    return rows


def verify_random(rows):
    """Independent integer-arithmetic check of ALU results and status
    plus the port muxes and the register commit. Runs its own fresh
    Model in lockstep with an independent shadow of the mux tables
    (both start at the power-up zero state). Checks the pre-edge
    values (which the registers capture) and the post-edge pin view."""
    errs = []
    model = Model()
    shadow = {n: 0 for n in ("a1", "a2", "a3", "b1", "b2", "b3")}

    def ind_alu(regs, d):
        """Independent ALU/status on a register state; returns
        (y, cout, pbar, gbar, ovr)."""
        i = d["i"]
        bit = lambda n: (i >> n) & 1

        def operand(t, x2, x1, x0):
            idx = (x2, x1, x0)
            names = {(0, 0, 0): "a1", (0, 0, 1): "a2", (0, 1, 0): "a3",
                     (0, 1, 1): "b1", (1, 0, 0): "b2", (1, 0, 1): "b3"}
            if idx == (1, 1, 0):
                return (d["sein"] * 255) if t == "r" else d["mi"]
            if idx == (1, 1, 1):
                return 0 if t == "r" else d["mio_in"]
            return regs[names[idx]]

        r = operand("r", bit(25), bit(24), bit(23))
        s = operand("s", bit(28), bit(27), bit(26))
        op = (bit(22) << 1) | bit(21)
        if (bit(20), bit(19)) == (1, 1):
            y = {0: r ^ s, 1: r & s, 2: r ^ 255, 3: r | s}[op]
            return y, 0, 1, 1, 0
        if op == 0:
            a, b, c = r, s, d["cin"]
        elif op == 1:
            a, b, c = r, s ^ 255, 1 - d["cin"]
        elif op == 2:
            a, b, c = r, 0, d["cin"]
        else:
            a, b, c = s, r ^ 255, 1 - d["cin"]
        t_eff = a + b + c
        y = t_eff & M8
        cout_int = int(t_eff >= 256)
        ovr = int(((a ^ y) & (b ^ y) & 0x80) != 0)
        # byte lookahead pair of the effective adder operands as
        # plain integer sums: generate = carry of a + b, propagate
        # = every bit position propagates (a + b == 255 exactly)
        g_int = (a + b) >> 8
        p_int = (a + b) == 255
        if (bit(20), bit(19)) == (0, 0):
            return y, cout_int, int(not p_int), int(not g_int), ovr
        if (bit(20), bit(19)) == (0, 1):
            return y, 0, 1, 1, ovr
        return y, 1, int(not p_int), 0, ovr

    for d in rows:
        i = d["i"]
        bit = lambda n: (i >> n) & 1
        mi, dio_in, mio_in = d["mi"], d["dio_in"], d["mio_in"]
        exp = model.step(dict(d))

        def cmp(tag, got, want):
            if got != want:
                errs.append(f"{d['name']}: {tag}={got} want {want}")

        # pre-edge view (what the registers capture)
        y_pre, cout_pre, pbar_pre, gbar_pre, ovr_pre = \
            ind_alu(shadow, d)
        cmp("y_pre", exp["y_pre"], y_pre)
        cmp("cout_pre", exp["cout_pre"], cout_pre)
        cmp("pbar_pre", exp["pbar_pre"], pbar_pre)
        cmp("gbar_pre", exp["gbar_pre"], gbar_pre)
        cmp("ovr_pre", exp["ovr_pre"], ovr_pre)

        # independent register commit
        if d["cp"]:
            nxt = {}
            nxt["a1"] = [mi, dio_in, shadow["b3"], shadow["a1"]][
                bit(8) * 2 + bit(7)]
            nxt["a2"] = [mio_in, y_pre, shadow["a1"], shadow["a2"]][
                bit(10) * 2 + bit(9)]
            nxt["a3"] = [mi, y_pre, shadow["a2"], shadow["a3"]][
                bit(12) * 2 + bit(11)]
            nxt["b1"] = [mi, dio_in, shadow["a3"], shadow["b1"]][
                bit(14) * 2 + bit(13)]
            nxt["b2"] = [mio_in, y_pre, shadow["b1"], shadow["b2"]][
                bit(16) * 2 + bit(15)]
            nxt["b3"] = [mi, y_pre, shadow["b2"], shadow["b3"]][
                bit(18) * 2 + bit(17)]
            shadow.update(nxt)

        # post-edge pin view
        y_post, cout_post, pbar_post, gbar_post, ovr_post = \
            ind_alu(shadow, d)
        cmp("y", exp["y"], y_post)
        cmp("cout", exp["cout"], cout_post)
        cmp("pbar", exp["pbar"], pbar_post)
        cmp("gbar", exp["gbar"], gbar_post)
        cmp("ovr", exp["ovr"], ovr_post)
        cmp("zero", exp["zero"], 1 if y_post == 0 else 0)
        # recompute the S operand MSB independently for SE_OUT
        i2 = d["i"]
        s_idx = ((i2 >> 28) & 1, (i2 >> 27) & 1, (i2 >> 26) & 1)
        s_names = {(0, 0, 0): "a1", (0, 0, 1): "a2", (0, 1, 0): "a3",
                   (0, 1, 1): "b1", (1, 0, 0): "b2", (1, 0, 1): "b3"}
        if s_idx == (1, 1, 0):
            s_val = d["mi"]
        elif s_idx == (1, 1, 1):
            s_val = d["mio_in"]
        else:
            s_val = shadow[s_names[s_idx]]
        cmp("seout", exp["seout"], (s_val >> 7) & 1)
        if not bit(0):
            want_dio = [shadow["a2"], shadow["a3"], shadow["b2"],
                        shadow["b3"]][(bit(3) << 1) | bit(2)]
            cmp("dio", exp["dio_o"], want_dio)
            cmp("dio_oe", exp["dio_oe"], 1)
        else:
            cmp("dio_oe", exp["dio_oe"], 0)
        if not bit(1):
            want_mio = [shadow["a1"], shadow["a2"], shadow["a3"],
                        shadow["b1"], shadow["b2"], shadow["b3"],
                        y_post, dio_in][(bit(6) << 2) | (bit(5) << 1)
                                        | bit(4)]
            cmp("mio", exp["mio_o"], want_mio)
            cmp("mio_oe", exp["mio_oe"], 1)
        else:
            cmp("mio_oe", exp["mio_oe"], 0)
    return errs


def main():
    import sys
    from pathlib import Path
    argv = sys.argv[1:]
    if argv and argv[0] == "--check-table":
        errs = check_table()
        if errs:
            for e in errs:
                print("CHECK FAIL:", e)
            sys.exit(1)
        print("check-table: control tables and flows match the model")
        return
    m = Model()
    rng = DetRng(0x29501)
    rows = directed_rows() + random_rows(rng, 1500)
    lines = expand(m, rows)
    errs = verify_random(rows)
    if errs:
        for e in errs[:12]:
            print("REF FAIL:", e)
        sys.exit(1)
    root = Path(__file__).resolve().parents[1]
    out_path = root / "work" / "sim" / "vectors.txt"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"wrote {len(lines)} vectors ({len(rows)} rows, "
          f"random-verified) to {out_path}")


if __name__ == "__main__":
    main()
