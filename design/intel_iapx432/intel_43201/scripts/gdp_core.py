"""Reference model of whole instructions: operands, operand stack, data operators, branches.

Written from 171860-004 pp.6-3, 7-22 to 7-27, 8-22, 10-15 to 10-66 without the RTL. It joins
the address model (gdp_address.py), the data operator model (gdp_model.py) and the encoder.
check_programs.py compares it with the AdaPX emulator; gen_program_vectors.py makes the tests
of intel_gdp_core from it.

An instruction is a dict: name, row, fmt, refs (as gdp_address.effective takes them), branch
(None or (absolute, value)), length in bits; or {"fault": code, "length": bits} for one that
cannot be decoded.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "intel_43202", "scripts"))
import gdp_address as adr                              # noqa: E402
import gdp_encoder as enc                              # noqa: E402
import gdp_float                                       # noqa: E402
import gdp_model as model                              # noqa: E402

IP_OVERFLOW, DISPLACEMENT = 0x0020, 0x0400             # [pp.12-9, 12-30]
FETCH_FAULT = 0x0400                                   # [p.12-11]; also undefined opcodes (A8)
DATA_FAULT = {model.DOMAIN: 0, model.OVERFLOW: 1, model.UNDERFLOW: 2, model.INEXACT: 3}
READS_LAST = {"BR_T", "BR_F", "BR_INDIRECT"}           # the last operand is a source
MODIFIES = {"INS_SO", "INS_O"}                         # the destination is also a source
FLOW = READS_LAST | {"BR"}


def built(row):
    """Operators of stages 4 and 5: every data operator, and the branches in one instruction object."""
    return row["mnemonic"] in FLOW or row["group"] != "OBJECT"


class Core:
    def __init__(self, unit, ip, sp, status=0, trap=False):
        """status: of the context, with rounding and precision; trap: inexact control of the process."""
        self.fpu = gdp_float.Exact(status, trap)
        self.unit, self.ip, self.sp, self.tos = unit, ip, sp, None
        self.post_sp, self.lowest, self.events = sp, sp, set()

    # ------------------------------------------------------------ operand stack
    def spill(self):
        """The top-of-stack register goes to memory."""
        if self.tos is not None:
            self.unit.part(0, "DP", self.sp - 2, 2, True, self.tos, use="stack")
            self.tos = None
            self.events.add("spill")

    def pop(self, size, keep=False):
        n = max(size, 2)                               # a byte takes one element [p.7-25]
        if self.sp < n:
            raise adr.Fault(adr.STACK | adr.OVERFLOW, 0, self.sp)
        if self.tos is not None and n == 2:
            value = self.tos & (1 << 8 * size) - 1
            self.events.add("pop from the register")
            if not keep:
                self.tos = None
        else:
            self.spill()
            value = self.unit.part(0, "DP", self.sp - n, size, False, use="stack")
        self.lowest = min(self.lowest, self.sp - n)
        if not keep:
            self.sp -= n
        return value

    def room(self, size):
        n = max(size, 2)
        if self.sp + n > min(self.unit.s[0].data_length, 0xFFFF):
            raise adr.Fault(0x4000 | adr.STACK | adr.OVERFLOW, 0, self.sp)
        return n

    def push(self, size, value):
        n = self.room(size)
        self.spill()
        if n == 2:
            self.tos = value & (1 << 8 * size) - 1     # upper half of a byte: 0 (B35)
        else:
            self.unit.part(0, "DP", self.sp, size, True, value, use="stack")
        self.sp += n

    # ------------------------------------------------------------- instructions
    def run(self, ins):
        before = self.ip, self.sp, self.tos
        self.events, self.lowest = set(), self.sp
        try:
            self.body(ins)
        except adr.Fault as f:
            # A Domain Error comes before the operation and restores the pointer first [p.8-22]
            self.post_sp = before[1] if f.code == DATA_FAULT[model.DOMAIN] else self.sp
            self.ip, self.sp, self.tos = before
            raise

    def body(self, ins):
        if "fault" in ins:
            raise adr.Fault(ins["fault"])
        name, row, unit = ins["name"], ins["row"], self.unit
        following = self.ip + ins["length"]
        if following > 0xFFFF and name not in FLOW:
            raise adr.Fault(IP_OVERFLOW)
        places, sizes, last = enc.FORMATS[row["order"]][ins["fmt"]], row["bytes"], row["order"]
        self.where, values, formed = {}, {}, {}

        def fetch(n):
            if places[n - 1] not in (1, 2, 3):
                return self.pop(sizes[n - 1])
            return unit.get(n, where=self.where[n])

        # Operands in their order [p.7-26], but the value nearer to the top first
        order = [2, 1, 3] if places[:1] == ("s2",) else range(1, last + 1)
        for n in order:
            p, size = places[n - 1], sizes[n - 1]
            writing = n == last and name not in READS_LAST
            if p in (1, 2, 3):
                if p not in formed:
                    formed[p] = adr.effective(unit, ins["refs"][p - 1], size, lambda: self.pop(2))
                self.where[n] = formed[p]              # formed once, checked for each operand (A9)
                unit.form(n, *formed[p], size, writing, name in MODIFIES or not writing)
            elif writing and name not in MODIFIES:
                self.room(size)
            if n != last:
                values[n] = fetch(n)
        if name in FLOW:
            return self.branch(name, ins, following, fetch)
        operands = [values[n] for n in range(1, last)]
        if name in MODIFIES:
            operands.append(fetch(last))
        if name[:3] == "SAV":
            result = self.pop(sizes[0], keep=True)
        else:
            try:
                result = model.execute(name, operands, self.fpu)
            except model.Fault as f:
                fault = adr.Fault(DATA_FAULT[str(f)])
                fault.exceptional = getattr(f, "result", None)
                raise fault from None
        if places[last - 1] in (1, 2, 3):
            unit.put(last, result, where=self.where[last])
        else:
            self.push(sizes[last - 1], result)
        self.ip = following
        return None

    def branch(self, name, ins, following, fetch):
        if name == "BR_INDIRECT":
            target = fetch(1)
        else:
            taken = name == "BR" or (fetch(1) & 1) == (name == "BR_T")
            absolute, value = ins["branch"]
            target = value if absolute else self.ip + value - (value >> 9 << 10)
            if not taken:
                target = None
        self.events.add("not taken" if target is None else "backward" if target < self.ip else "forward")
        if target is None:
            if following > 0xFFFF:
                raise adr.Fault(IP_OVERFLOW)
            target = following
        elif not 0 <= target <= 0xFFFF:                # no wraparound [p.7-23]
            raise adr.Fault(IP_OVERFLOW)
        elif target >> 3 >= self.unit.s[6].data_length:
            raise adr.Fault(DISPLACEMENT)
        self.ip = target
