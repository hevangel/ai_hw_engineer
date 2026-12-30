"""Reference model of whole instructions: operands, operand stack, data operators, branches,
context-level faults and tracing. The object operators are in gdp_objects.py.

Written from 171860-004 pp.6-3, 7-22 to 7-27, 8-22, 8-23, 10-15 to 10-67, 12-1 to 12-9, 12-35 to
12-37 without the RTL. It joins the address model (gdp_address.py), the data operator model
(gdp_model.py) and the encoder. check_programs.py compares it with the AdaPX emulator;
gen_program_vectors.py makes the tests of intel_gdp_core from it.

An instruction is a dict: name, row, fmt, refs (as gdp_address.effective takes them), branch
(None or (absolute, value)), length in bits; or {"fault": code, "length": bits} for one that
cannot be decoded.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "intel_43202", "scripts"))
import gdp_address as adr                              # noqa: E402
import gdp_create                                      # noqa: E402
import gdp_encoder as enc                              # noqa: E402
import gdp_float                                       # noqa: E402
import gdp_model as model                              # noqa: E402
import gdp_objects                                     # noqa: E402
import gdp_port                                        # noqa: E402
import gdp_process                                     # noqa: E402
import gdp_storage                                     # noqa: E402
import gdp_switch                                      # noqa: E402

IP_OVERFLOW, DISPLACEMENT = 0x0020, 0x0400             # [pp.12-9, 12-30]
FETCH_FAULT = 0x0400                                   # [p.12-11]; also undefined opcodes (A8)
DOMAIN_INDEX = 0x0202                                  # Domain Access Index Overflow, B2, B41
DATA_FAULT = {model.DOMAIN: 0, model.OVERFLOW: 1, model.UNDERFLOW: 2, model.INEXACT: 3}
OBJECT = {"COPY_AD", "NULL_AD", "AMPLIFY_RIGHTS", "RESTRICT_RIGHTS", "RETRIEVE_TYPE_DEF", "INSPECT_AD", "INSPECT_OBJ",
          "EQL_ACCESS", "MOV_TO_EDV", "MOV_FM_EDV", "ENTER_ENV_1", "ENTER_ENV_2", "ENTER_ENV_3", "COPY_PRCS_GLOBALS",
          "SET_CTXT_MODE", "ADJ_SP", "CALL", "CALL_THRU_DOMAIN", "RET", "RET_FAULT"} | gdp_storage.NAMES | gdp_create.NAMES | gdp_process.NAMES | gdp_port.NAMES | gdp_switch.NAMES  # of stages 7 to 9
WRITES = {"INSPECT_AD", "MOV_FM_EDV", "EQL_ACCESS", "ADJ_SP", "LOCK_OBJ", "MOV_FM_ICT", "READ_PRCS_CLOCK", "SEND_PSOR", "READ_PSOR_STATUS"} | gdp_port.NAMES - gdp_port.SURROGATES       # those with a result
BRANCHES = {"BR_T", "BR_F", "BR_INDIRECT", "BR_ISEG", "BR_ISEG_WO_TRACE"}
MODIFIES = {"INS_SO", "INS_O"} | gdp_storage.ATOMIC    # the destination is also a source
READS_LAST = BRANCHES | OBJECT - WRITES - MODIFIES     # the last operand is a source
FLOW = BRANCHES | {"BR", "RET", "RET_FAULT"}                             # can replace the IP and do not use the next one
SEGMENT_BRANCH = {"BR_ISEG", "BR_ISEG_WO_TRACE", "BR_ISEG_LINK"}
CONTROL = FLOW - OBJECT | SEGMENT_BRANCH | {"BREAKPOINT"}
EVENT = {"RET": 2, "RET_FAULT": 3}                     # trace event codes [p.12-37], B51
HANDLER, TRACE = 0, 4                                  # domain access indices [pp.12-1, 12-35]
ENTRY = 64                                             # first instruction of an instruction object
CONTEXT_FAULTED, VECTOR, ENABLE = 1 << 2, 1 << 3, 1 << 6         # process status [pp.9-40, 9-41]


def built(row):
    """All operators."""
    return row["mnemonic"] in CONTROL | OBJECT or row["group"] != "OBJECT"


def operator_ids():
    """Operator ID# [pp.10-2 to 10-8]: operators with the same opcode share one, the three branches
    with a branch reference have none, and 221 is not used."""
    out, n, seen = {}, 0, {}
    for row in enc.load():
        name, code = row["mnemonic"], (row["class"], row["opcode"])
        if name in ("BR", "BR_T", "BR_F"):
            out[name] = 0
        elif code in seen:
            out[name] = seen[code]
        else:
            n += 2 if name == "BLK_MOV" else 1
            out[name] = seen[code] = n
    return out


OPERATOR_ID = operator_ids()


class Core(gdp_objects.Objects, gdp_storage.Storage, gdp_create.Create, gdp_process.Process, gdp_switch.Switching):
    def __init__(self, unit, ip, sp, status=0, process_status=0, dai=2 << 2):
        """status, process_status: with rounding, precision, inexact control and trace mode.
        unit.s[4] is the process object, unit.s[5] the processor object."""
        self.status, self.process_status, self.dai = status, process_status, dai
        self.unit, self.ip, self.sp, self.tos = unit, ip, sp, None
        self.post_sp, self.lowest, self.events = sp, sp, set()
        self.moved = self.quiet = False                # a new instruction object; no trace event now
        self.hushed = False                            # quiet, for the instruction that executes
        self.a = self.b = self.r = 0                   # operands 1 and 2, result: for the fault data area
        self.fault = None                              # of the last step
        self.bottom = 16                               # first stack element, as far as a CALL has named it
        self.system_clock = 0                          # advanced by PCLK/
        self.halted = False                            # idle: no process to run
        self.period, self.used = 0xFFFF, 0             # service period and the time used of it
        self.ticks = 0                                 # of the system clock, during the next step

    @property
    def fpu(self):
        return gdp_float.Exact(self.status, bool(self.process_status >> 13 & 1))

    # ------------------------------------------------------------------- steps
    @property
    def trace_next(self):
        """Is there a trace event before the next instruction? [p.12-35]"""
        mode = self.process_status >> 4 & 3
        return bool(self.process_status & ENABLE) and not self.quiet and (mode == 3 or mode == 2 and self.moved)

    @property
    def expired(self):
        """The service period of the process has ended. A trace event goes first."""
        return not self.halted and not self.trace_next and self.used > 0 and self.used >= self.period

    def tick(self):
        """The system clock advances; the time counts for the process that runs."""
        self.system_clock = self.system_clock + self.ticks & 0xFFFF
        self.used = min(self.used + self.ticks, 0xFFFF)
        self.ticks = 0

    def look_again(self):
        """An idle processor after the system clock has advanced: selection again."""
        self.events, self.fault, self.halted = set(), None, False
        self.tick()
        context = self.dispatch()
        self.halted = context is None

    def step(self, ins):
        """The next event: a trace event, or this instruction with the start of its fault handler.
        A fault that has no handler here stops the processor: it is raised."""
        expired = self.expired                         # before this step changes what it depends on
        self.events, self.fault = set(), None
        traced = self.trace_next
        self.hushed = self.quiet
        self.moved = self.quiet = False
        self.a = self.b = self.r = 0
        self.before = self.ip, self.sp, self.tos       # a RETURN puts the caller's here
        self.lowest, self.memory, self.following = self.sp, 0, self.ip
        self.tick()
        try:
            if expired:
                try:
                    self.time_out()
                except adr.Fault as f:                 # of the processor level: stage 10, part 3
                    raise gdp_port.Unmodelled(f"fault {f.code:04x} at a timeout") from f
                self.halted = "idle" in self.events
                return "timeout"
            if traced:
                code = EVENT.get(ins["name"], 1) if "fault" not in ins else 1
                self.events.add(f"trace event {code}")
                self.trace(self.dai, self.ip, code)
            else:
                self.run(ins)
        except adr.Fault as f:
            self.fault = f
            if f.code == DATA_FAULT[model.DOMAIN]:     # comes before the operation: the stack is as before [p.8-23]
                self.sp, self.tos = self.before[1:]
            self.post_sp = self.sp
            self.enter_fault(f, 0 if traced or "fault" in ins else OPERATOR_ID[ins["name"]], self.before)
        return "trace" if traced else "fault" if self.fault else "done"

    # ----------------------------------------------------- instruction objects
    def open(self, dai, ip):
        """The instruction object at this index of the defining domain. Returns its AD."""
        unit = self.unit
        domain = unit.part(0, "AP", 3, 4, False)
        unit.resolve(8, domain, kind=2)
        try:
            ad = unit.part(8, "AP", dai >> 2, 4, False)
        except adr.Fault as f:
            if f.code >> 5 & 15 == adr.OVERFLOW >> 5:
                f.code = DOMAIN_INDEX
            raise
        unit.resolve(6, ad, kind=3)
        if ip >> 3 >= unit.s[6].data_length:
            raise adr.Fault(DISPLACEMENT)
        self.target = dai, ip
        return ad

    def set_status(self, value):
        if value != self.process_status:
            self.unit.part(4, "DP", 20, 2, True, value)
            self.process_status = value

    def moved_to(self, ad):
        """The trace right of the instruction object is copied to the process status [p.9-41]."""
        self.set_status(self.process_status & ~ENABLE | (ad >> 2 & 1) << 6)

    def commit(self):
        self.dai, self.ip = self.target
        self.moved = True

    def trace(self, dai, ip, code, status=None):
        """A trace event [pp.12-35 to 12-37]."""
        self.open(TRACE, ENTRY)
        if code != 4:
            self.unit.part(0, "DP", 8, 2, True, dai)
            self.unit.part(0, "DP", 10, 2, True, ip)
        self.unit.part(0, "DP", 12, 2, True, code)
        self.set_status((self.process_status if status is None else status) & ~ENABLE)
        self.commit()

    def enter_fault(self, fault, number, before):
        """A context-level fault [pp.12-1, 12-5 to 12-8]. Others, and a fault in here, stop (B40)."""
        code, unit, status = fault.code, self.unit, self.process_status
        kind, level = code >> 5 & 15, code >> 9 & 3
        if (kind or level) and (not kind and level == 3 or status & VECTOR):
            self.events.add("not a context-level fault")
            raise fault
        try:
            handler = self.open(HANDLER, ENTRY)
            processor = unit.part(5, "DP", 2, 2, False)
            context = unit.part(4, "AP", 3, 4, False)
            pre_ip, pre_sp, pre_tos = before
            full = [tos is not None for tos in (pre_tos, self.tos)]
            after = not kind and not level and code in (1, 2, 3)         # after the operation
            fields = [self.dai, self.following & 0xFFFF, pre_ip, self.post_sp - 2 * full[1], pre_sp - 2 * full[0],
                      self.memory | getattr(fault, "inexact", False) << 1 | full[0] << 2 | full[1] << 3,
                      status, processor, number, code, fault.selector, fault.displacement]
            for k, value in enumerate(fields):
                unit.part(4, "DP", 48 + 2 * k, 2, True, value)
            unit.part(4, "DP", 76, 10, True, self.a)                     # second item: operand 1, B14
            unit.part(4, "DP", 86, 10, True, self.r if after else self.b)
            unit.part(4, "AP", 11, 4, True, context)
            status = status & ~ENABLE | CONTEXT_FAULTED | (handler >> 2 & 1) << 6
            if status & ENABLE and status >> 4 & 3:
                self.events.add("trace event 4")
                self.trace(0, 0, 4, status)
            else:
                self.set_status(status)
                self.commit()
            self.events.add("handler")
        except adr.Fault as f:
            self.events.add(f"no handler: {f.code:04x}")
            raise fault from f

    # ------------------------------------------------------------ operand stack
    def save_context(self):
        """The context cache goes to memory at a suspension [p.6-4]."""
        self.spill()
        for offset, value in ((0, self.status), (2, self.sp), (4, self.dai), (6, self.following)):
            self.unit.part(0, "DP", offset, 2, True, value)

    def enter_context(self):
        """The context in S11 of a process that is bound: its domain, instruction object and
        environments, then as at a RETURN."""
        unit = self.unit
        first, second = unit.part(11, "DP", 0, 4, False), unit.part(11, "DP", 4, 4, False)
        dai, ip = second & 0xFFFF, second >> 16
        unit.resolve(8, unit.part(11, "AP", 3, 4, False), kind=gdp_objects.DOMAIN)
        code = self.domain_entry(8, dai >> 2)
        unit.resolve(9, code, kind=gdp_objects.INSTRUCTIONS)
        if ip >> 3 >= unit.s[9].data_length:
            raise adr.Fault(DISPLACEMENT)
        for env in (1, 2, 3):
            ad = unit.part(11, "AP", 4 + env, 4, False)
            unit.s[11 + env] = None
            if ad & 1:
                unit.resolve(11 + env, ad)
        self.moved_to(code)
        for env in (1, 2, 3):
            unit.move(env, 11 + env)
        self.switch(first & 0xFFFF, first >> 16, dai, ip)
        self.bottom = 16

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
        if "fault" in ins:
            raise adr.Fault(ins["fault"])
        name, row, unit = ins["name"], ins["row"], self.unit
        following = self.following = self.ip + ins["length"]
        places, sizes, last = enc.FORMATS[row["order"]][ins["fmt"]], row["bytes"], row["order"]
        self.memory = int(last > 0 and name not in READS_LAST and places[-1] in (1, 2, 3))
        if following > 0xFFFF and name not in FLOW:
            raise adr.Fault(IP_OVERFLOW)
        self.where, values, formed = {}, {}, {}

        def fetch(n, half=0):
            if places[n - 1] not in (1, 2, 3):
                return self.pop(sizes[n - 1])
            return unit.get(n, half, where=self.where[n])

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
            elif writing and name not in MODIFIES and name != "ADJ_SP":         # that changes the stack first
                self.room(size)
            if n != last:
                values[n] = fetch(n)
                self.a, self.b = values.get(1, 0), values.get(2, 0)
        if name in SEGMENT_BRANCH:
            return self.segment_branch(name, fetch(1) if last == 1 else values[1], places[-1])
        if name == "BREAKPOINT":
            self.events.add("trace event 5")
            return self.trace(self.dai, following, 5)
        if name in FLOW and name not in OBJECT:
            return self.branch(name, ins, following, fetch)
        operands = [values[n] for n in range(1, last)]
        if name in READS_LAST and last:
            operands.append(fetch(last))
        if name in MODIFIES:
            if name in gdp_storage.ATOMIC:
                self.room(sizes[-1])                   # for the old value, B57
            operands.append(fetch(last, int(name in gdp_storage.ATOMIC)))
        if name in gdp_storage.ATOMIC:
            self.atomic(name, operands, last, places[-1] not in (1, 2, 3), sizes[-1])
            self.ip = following
            return None
        if name in OBJECT:
            result = getattr(self, "op_" + name.lower())(*operands)
            if "suspended" in self.events:             # another process goes on, or none
                self.halted = "idle" in self.events
                return None
            if name not in WRITES:
                if name not in ("CALL", "CALL_THRU_DOMAIN", "RET", "RET_FAULT"):
                    self.ip = following
                return None
        elif name[:3] == "SAV":
            result = self.pop(sizes[0], keep=True)
        else:
            try:
                result = model.execute(name, operands, self.fpu)
            except model.Fault as f:
                fault = adr.Fault(DATA_FAULT[str(f)])
                # Integers: the item holds operand 1, as note (2) on p.12-17 says for conversions (B42).
                fault.exceptional = getattr(f, "result", None)
                fault.inexact = getattr(f, "inexact", False)
                self.r = self.a if fault.exceptional is None else fault.exceptional
                raise fault from None
        if places[last - 1] in (1, 2, 3):
            unit.put(last, result, where=self.where[last])
        else:
            self.push(sizes[last - 1], result)
        self.ip = following
        return None

    def segment_branch(self, name, value, place):
        ad = self.open(value & 0xFFFC, value >> 16)
        self.moved_to(ad)
        self.events.add("to an open object" if ad & 4 else "to a closed object")
        if name == "BR_ISEG_LINK":
            link = self.dai | self.following << 16
            if place in (1, 2, 3):
                self.unit.put(2, link, where=self.where[2])
            else:
                self.push(4, link)
        self.commit()
        self.quiet = name == "BR_ISEG_WO_TRACE"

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
