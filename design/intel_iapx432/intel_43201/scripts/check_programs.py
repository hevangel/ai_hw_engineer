#!/usr/bin/env python3
"""Compare the model of whole instructions (gdp_core.py) with the AdaPX emulator.

check_programs.py PATH/libadapx.so [instructions per process]

Programs run on both, one step at a time: random ones, and one for each fault of each data
operator. After each step the place of the next instruction, the stack pointer, the stack, the
context and process status and the rest of the memory must agree; after a fault with a handler
also every field of the fault data area. See check_adapx.py for AdaPX.
"""
import collections
import ctypes as C
import multiprocessing
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE]
import gdp_programs as programs                        # noqa: E402  (sets the path of the 43202)
import check_microcode as mc                           # noqa: E402
import gdp_address as adr                              # noqa: E402
import gdp_create                                      # noqa: E402
import gdp_core as core                                # noqa: E402
import gdp_image as img                                # noqa: E402
import gdp_port                                        # noqa: E402
import gdp_space as space                              # noqa: E402
import gdp_storage                                     # noqa: E402
import gdp_switch                                      # noqa: E402

U32 = C.c_uint32


class AdaPX:
    def __init__(self, lib, image, start):
        self.lib, self.image, self.ram = lib, image, bytearray(image.ram)
        self.buffer = (C.c_uint8 * len(self.ram)).from_buffer(self.ram)
        self.state = lib.adapx_create(start)

    def get(self, address, size):
        return int.from_bytes(self.ram[address:address + size], "little")

    def step(self):
        ip, detail = U32(), U32()
        status = self.lib.adapx_machine_step(self.state, self.buffer, len(self.ram), 1, self.image.code,
                                             self.image.context, C.byref(ip), C.byref(detail))
        return status, ip.value


AREA = img.FAULT_AREA
MOVES = {"CALL", "CALL_THRU_DOMAIN", "RET"}
ENTERS = MOVES | {"RET_FAULT", "ENTER_ENV_1", "ENTER_ENV_2", "ENTER_ENV_3"}   # load the environments again


PROCESSES = [img.PROCESS] + [img.READY_OBJECT[f"P{k}"][1] for k in range(2)]
CARRIERS = [img.OBJECT["CARRIER"][1]] + [img.READY_OBJECT[f"C{k}"][1] for k in range(2)]
TWO_OPCODES = {"SET_PRCS_MODE", "SEND", "RECEIVE", "SEND_PRCS", "DELAY_PRCS"}
READY_CONTEXTS = [img.READY_OBJECT[f"X{k}"][1] for k in range(2)]
CONTEXTS = [(base, 0x100) for base in READY_CONTEXTS] + [(img.CONTEXT, 0x410)] + \
    [(img.SYSTEM_OBJECT[f"CONTEXT{k}"][1], img.CONTEXT_ROOM[0]) for k in range(1, img.CONTEXTS + 1)]
DESCRIPTORS = [img.DIRECTORY + 16 * d for d in range(16)] + [img.OBJECTS + 16 * k for k in range(16)] + [img.PROCESSORS + 16] + \
    [0x4000 + 16 * t for t in range(len(space.TABLES) * space.ENTRIES)] + [img.SYSTEM + 16 * k for k in range(1, img.SYSTEM_ENTRIES)] + \
    [img.HEAP_AT + 16 * k for k in range(1, img.HEAP_ENTRIES)]


def comparable(ram, current, switched=False):
    """Memory without what is not defined: Accessed and Altered, and what lies above the stack of each
    context. After a RETURN the whole data part of the context is unused. current is the context of the
    first process; each of the other processes has one context, always in use."""
    r = bytearray(ram)
    for at in DESCRIPTORS:
        r[at] &= 0x3F
    for process in PROCESSES:
        r[process + 22:process + 26] = bytes(4)        # process clock, B67
        if switched:
            r[process + 20] &= ~0x40                   # AdaPX leaves Trace Enable as it was at a binding (B77)
    for base, room in CONTEXTS:
        sp = int.from_bytes(r[base + 2:base + 4], "little") if base <= current or base in READY_CONTEXTS else 0
        r[base + sp:base + room] = bytes(max(room - sp, 0))
    for name, (_, fence, _, _, kind) in {**img.OBJECT, **img.SYSTEM_OBJECT}.items():
        if kind == 7:
            r[fence + 10:fence + 12] = bytes(2)        # port time, B72
    return bytes(r)


def flushed(c):
    """Our memory with what the context cache holds."""
    if c.unit.s[0] is None:                            # idle: everything has gone to memory
        return bytearray(c.unit.memory.ram)
    r, base = bytearray(c.unit.memory.ram), c.unit.s[0].data
    for k, v in ((2, c.sp), (4, c.dai), (6, c.ip)):
        r[base + k:base + k + 2] = v.to_bytes(2, "little")
    if c.tos is not None:
        r[base + c.sp - 2:base + c.sp] = c.tos.to_bytes(2, "little")
    return r


def chapter_11(p, c, other, ins, place):
    """AdaPX takes the chapter 11 opcode where the manual has two (A1): it gets the instruction in that
    form for this step. Returns what to put back."""
    row = ins.get("row")
    if not row or row["ch11_opcode"] in ("none", row["opcode"]) or ins["name"] not in TWO_OPCODES:
        return None
    code, width = programs.enc.bits(row["ch11_opcode"])     # the opcode is the last field
    base, ip = place
    first = ip + ins["length"] - width
    at, n = base + first // 8, (first % 8 + width + 7) // 8
    old = bytes(other.ram[at:at + n])
    mask = (1 << width) - 1 << first % 8
    other.ram[at:at + n] = (int.from_bytes(old, "little") & ~mask | code << first % 8).to_bytes(n, "little")
    return at, old


def different_rule(ins, c):
    """Cases in which AdaPX follows another rule on purpose or by its construction."""
    if ins.get("name") not in ("CALL", "CALL_THRU_DOMAIN", "RET", "RET_FAULT") and \
            any(a[5] == 3 and (b <= a[3] < b + 8 or b + 14 <= a[3] < b + n) for a in c.unit.log for b, n in CONTEXTS):
        return "context data part as an operand"       # not defined while it runs [p.6-3]
    if ins.get("name") in gdp_storage.NAMES and \
            any(a[1] and a[5] == 3 and img.PROCESS <= a[3] < img.PROCESS + 48 for a in c.unit.log):
        return "process object written by an operator"  # not defined while the process runs [p.6-3]
    if ins.get("name") in ("CALL", "CALL_THRU_DOMAIN") and not c.fault and c.unit.s[0].level != \
            int.from_bytes(c.unit.memory.ram[img.PROCESS + 2:img.PROCESS + 4], "little"):
        return "allocation level changed by the program: AdaPX writes the level of the new context"        # B48
    if ins.get("name") == "RETRIEVE_TYPE_DEF" and c.unit.s[8] is not None and c.unit.s[8].interconnect:
        return "type definition of an interconnect object: no rule in the manual"     # B59
    if ins.get("name") in core.OBJECT and ins["name"] not in ENTERS and c.unit.s[0] is not None:
        fence = c.unit.s[0].access                     # AdaPX has no registers for the environments: B50
        if any(a[1] and fence - 32 <= a[3] < fence - 16 for a in c.unit.log):
            return "descriptor of an environment changed without entering it"
    if ins.get("name") in ("BLK_MOV", "LOCK_OBJ", "UNLOCK_OBJ") and c.fault and c.fault.code in (0x5F, 0x4E):
        return "a block move or lock in an object without a data part: AdaPX reports an overflow"
    if ins.get("name", "").startswith("ENTER_ENV") and not c.fault and \
            any(o is not None and o.interconnect for o in c.unit.s[1:4]):
        return "environment in the interconnect space: no rule in the manual"     # B68
    if "reserved object type" in c.events:
        return "type control object with a reserved object type: no rule in the manual"   # B62
    if "row" not in ins:
        return None
    if not ins["fmt"]:
        return None
    places, sizes = programs.enc.FORMATS[ins["row"]["order"]][ins["fmt"]], ins["row"]["bytes"]
    for n, r in enumerate(ins["refs"], 1):             # A9: AdaPX scales the index for each operand
        if r[4] is not None and len({z for p, z in zip(places, sizes) if p == n}) > 1:
            return "index shared by operands of different length"
    return None


def compare_area(c, ins, ours, theirs, kinds):
    """The fault data area. Returns the fields that differ, and makes both areas equal."""
    def get(r, at, size=2):
        return int.from_bytes(r[AREA + at:AREA + at + size], "little")

    wrong, code = [], get(ours, 18)
    mine, other = [get(ours, 2 * k) for k in range(12)], [get(theirs, 2 * k) for k in range(12)]
    # The stack pointer does not count the top-of-stack register, a bit of the status does [p.12-6].
    # AdaPX has no such register: its bits are 0.
    mine[3] += 2 * (mine[5] >> 3 & 1)
    mine[4] += 2 * (mine[5] >> 2 & 1)
    mine[5] &= ~0xC
    mine[6] &= ~0x40                                   # AdaPX updates trace enable at other times
    other[6] &= ~0x40
    if mine[8] == 0 and "fault" in ins:
        mine[1] = other[1]                             # not defined after a fault during decoding [p.12-6]
    if code == 0x0020:
        kinds["0020: address after the last one"] += 1
        mine[1] = other[1]
    if code == 0x0020 and mine[5] != other[5]:
        kinds["0020: AdaPX has no memory destination"] += 1
        mine[5] = other[5]
    if ins["name"] in ("SET_PRCS_MODE", "SEND_PSOR", *gdp_port.NAMES, *gdp_switch.NAMES) and \
            code in (0x005F, 0x0200, 0x0201, 0x0204, 0x0205, 0x0206, 0x0207, 0x0208, 0x0209, 0x020A, 0x020C):
        mine[10:] = other[10:]                         # AdaPX names no selector
    data = code < 4
    if ins["name"] == "DELAY_PRCS" and code == 2 and other[3] == mine[3] + 2:
        kinds["a delay that is not positive: AdaPX leaves the pop out of the stack pointer"] += 1
        return None
    if code == adr.AD_INVALID and mine[10] == 0 and ins["name"] in ("MOV_TO_ICT", "MOV_FM_ICT", "CREATE_TYPED_RFN"):
        kinds["null access descriptor: AdaPX names a selector, the model none (B81, open)"] += 1
        mine[10:] = other[10:]
    if code in (core.DOMAIN_INDEX, 0x0020, 0x0400, 0x7880, 0x3880) or code & 0x8040 == 0x8040:
        mine[10:] = other[10:]                         # selector and displacement not defined [pp.12-12 to 12-15]
    elif ins["name"] in ("CALL", "CALL_THRU_DOMAIN") and code < 0x0400:
        mine[10:] = other[10:]                         # AdaPX: the place of operand 2
    elif not data:
        if ins["name"] in core.OBJECT and code & 0x3800 in (0x2000, 0x3000):
            mine[11] = other[11]                       # the selector names the place [p.12-14]
        kinds["place of the fault compared"] += 1
    if (code in (0x7880, 0x0020) or ins["name"] == "ADJ_SP") and other[3] == mine[4] != mine[3]:
        kinds["7880, 0020: AdaPX leaves out the pops"] += 1              # B35
        return None
    if data and mine[5] != other[5] and mine[5] == other[5] | 2 and code == 1 and ins["name"] in ("CVT_TR_O", "CVT_TR_I") \
            and c.fault.exceptional >> 64 & 0x7FFF >= 16383 + 32:
        kinds["a number beyond 2**32: not inexact in AdaPX"] += 1        # B42
        mine[5] = other[5]
    wrong += [f"field {2 * k}: {a:x}, AdaPX {b:x}" for k, (a, b) in enumerate(zip(mine, other)) if a != b]
    if data:
        sizes = ins["row"]["bytes"][:-1] if ins["row"]["order"] > 1 else []
        items = [(28, sizes[0])] + ([(38, sizes[1])] if len(sizes) > 1 else []) if code == 0 and sizes else []
        if getattr(c.fault, "exceptional", None) is not None:
            items = [(38, 10)]
        for at, size in items:
            kinds["fault data item compared"] += 1
            if get(ours, at, size) != get(theirs, at, size):
                wrong.append(f"item {at}: {get(ours, at, size):x}, AdaPX {get(theirs, at, size):x}")
    return wrong


def run_program(p, lib, kinds, names, errors, limit):
    c, other = p.replay(), AdaPX(lib, p.image, p.start)
    dispatch = c.dispatch

    def later():
        c.system_clock += 1                            # AdaPX selects in a step of its own
        return dispatch()
    c.dispatch = later
    switched, main = False, img.CONTEXT            # the context of the first process
    first, done = {b.base: bytes(p.image.ram[b.base:b.base + b.size]) for b in p.codes.values()}, 0
    visits = collections.Counter()
    while done < limit:
        place = c.unit.s[6].data, c.ip
        traced, ins = c.trace_next, p.instructions.get(place)
        visits[place, c.sp] += 1
        if ins is None or visits[place, c.sp] > 4:
            break
        c.unit.log, fault, before = [], None, (c.ip, c.sp)
        code, bottom = None, c.bottom
        switcher, earlier = None, []
        c.system_clock = lib.adapx_port_clock(other.state) + 1       # AdaPX counts its steps
        sent_away = ins.get("name") in ("SEND_PRCS", "DELAY_PRCS")
        try:
            c.step(ins)
            events = set(c.events)
            if "bound" in events:
                # The process has changed. AdaPX binds and executes the first instruction of the new one
                # in its second step: that instruction is what gets compared from here on.
                switcher, earlier = ins["name"], [] if traced else [(ins, place)]
                names[switcher] += 1
                place = c.unit.s[6].data, c.ip
                traced, ins = c.trace_next, p.instructions.get(place)
                if ins is None:
                    break
                c.unit.log, before = [], (c.ip, c.sp)
                bottom = 16
                c.step(ins)
                events |= c.events
            elif ins["name"] in core.SEGMENT_BRANCH | MOVES and not traced and not c.fault and c.trace_next \
                    and c.process_status >> 4 & 3 == 2:
                following = p.instructions.get((c.unit.s[6].data, c.ip))
                if following is None:
                    break
                traced = True                          # AdaPX: part of the same step
                c.step(following)
                events |= c.events
                if following["name"] in core.EVENT:
                    kinds["trace event 1 before a RETURN in AdaPX"] += 1             # B51
                    break
        except adr.Fault as f:
            fault, events = f, c.events
        except gdp_port.Unmodelled:
            kinds["queue that does not end, or a deadline port: not modelled"] += 1
            break
        code = c.fault.code if c.fault else None
        ram = c.unit.memory.ram
        if any(ram[b:b + len(x)] != x for b, x in first.items()):
            break
        why = different_rule(ins, c)
        if why:
            kinds[why] += 1
            break
        global AREA
        AREA = c.unit.s[4].data + 48                   # the fault data area of the process that runs now
        low, zero = c.lowest < bottom, bytes(other.ram[AREA:AREA + 48])
        if ins["name"] in MOVES and not traced and not c.fault and ins.get("fmt"):
            # A CALL starts the stack of the new context: the pops of the caller are no longer seen
            places = programs.enc.FORMATS[ins["row"]["order"]][ins["fmt"]]
            popped = sum(max(z, 2) for p, z in zip(places, ins["row"]["bytes"]) if p not in (1, 2, 3))
            low |= before[1] - popped < bottom
        other.ram[AREA + 18:AREA + 20] = b"\xEE\xEE"
        changed = [chapter_11(p, c, other, i, at) for i, at in earlier + ([] if traced else [(ins, place)])]
        status, ip = other.step()
        if "suspended" in events and status == 0:
            status, ip = other.step()                  # selection and binding, or idle
            if status == 0 and "wake-up" in events and ip != c.ip and ip == place[1]:
                status, ip = other.step()              # it first takes the message that it has sent itself
        for put_back in changed:
            if put_back:
                other.ram[put_back[0]:put_back[0] + len(put_back[1])] = put_back[1]
        entered = other.get(AREA + 18, 2) != 0xEEEE
        if not entered:
            other.ram[AREA:AREA + 48] = zero
        done += 1
        kinds.update(events)
        names[ins["name"]] += 1
        where = f"{ins['name']} {ins.get('fmt')} {ins.get('refs')} at {place[0]:x} {before[0]:x}, stack pointer {before[1]}"
        theirs = other.get(AREA + 18, 2) if entered else None
        if ins["name"] == "undefined" and not traced:
            kinds["undefined opcode: no rule in the manual"] += 1        # A8
            break
        if low:
            kinds["below the first stack element"] += 1                  # B35
            break
        if code is not None:
            kinds[f"fault {code:04x}"] += 1
        if code is not None and (traced or events & {"trace event 2", "trace event 3"}):
            kinds["trace object not usable: AdaPX does not trace"] += 1  # B43
            break
        if ins["name"] in core.CONTROL and not traced and place[1] + ins["length"] > 0xFFFF and code != theirs:
            kinds["object operator that ends at the last address"] += 1  # B36
            break
        if code is not None and theirs is None:
            if status == 0 and fault is None:
                errors.append(f"{where}: fault {c.fault}, AdaPX none")
            else:
                kinds[f"fault {code:04x} without a code in AdaPX" if status else "stop"] += 1
            break
        if ins["name"] in core.MODIFIES and (code, theirs) == (0x60E0, 0x2080):
            kinds["no write rights and beyond the end: AdaPX reads first"] += 1      # B29
            break
        if ins["name"] in ("SET_PRCS_MODE", "SEND_PSOR") and (code, theirs) in ((0x0057, 0x005F), (0x0208, 0x0201)):
            kinds["SET_PRCS_MODE or SEND_PSOR with another object: AdaPX has its own test"] += 1    # B63, B66
            break
        if ins["name"] in gdp_port.NAMES | gdp_switch.NAMES and code != theirs and theirs in (0x005F, 0x0201):
            kinds["port operator with a malformed object: AdaPX checks its sizes first"] += 1
            break
        if ins["name"] in gdp_create.NAMES and code in (0x0204, 0x6080, 0x60E0) and theirs in gdp_create.REPAIRABLE:
            kinds["destination that cannot be written: AdaPX looks for storage first"] += 1      # B65
            break
        if ins["name"] == "ADJ_SP" and code == 0x7880 and code == theirs and comparable(flushed(c), main) \
                != comparable(other.ram, main):
            kinds["7880: AdaPX leaves out the pops"] += 1                     # B35
            break
        if ins["name"] in gdp_port.SURROGATES and code != theirs and theirs in (0x0209, 0x020C):
            kinds["surrogate carrier: AdaPX locks it before the other checks"] += 1          # B74
            break
        if code != theirs:
            if code is None or code != 0x0020 or theirs not in (0x3880, 0x7880):
                if (code, theirs) not in mc_known and (ins["name"], theirs) != ("AMPLIFY_RIGHTS", 0x57):
                    errors.append(f"{where}: fault {c.fault}, AdaPX {theirs if theirs is None else hex(theirs)}")
            else:
                kinds["0020 and a stack fault: the other one first"] += 1
            break
        if fault is not None:                          # no handler here: AdaPX has none either, or goes on without a trace
            kinds["stop"] += 1
            break
        if status:
            if ins["name"] in gdp_port.NAMES | gdp_switch.NAMES:
                kinds["port operator with a malformed object: AdaPX checks its sizes first"] += 1
                break
            if ins["name"] == "AMPLIFY_RIGHTS" and (c.unit.s[8].access_length < 4 or c.unit.s[8].refined):
                kinds["type control refined or without an access part: not for AdaPX"] += 1  # B49
                break
            if ins["name"] == "ADJ_SP" and (c.sp % 2 or c.sp < bottom):
                kinds["ADJ_SP to an odd place or below the first element: not for AdaPX"] += 1             # B52
                break
            if ins["name"] == "RET" and events & {"storage given back", "descriptors given back"}:
                kinds["local objects not allocated in order: not for AdaPX"] += 1                          # B53
                break
            errors.append(f"{where}: AdaPX {status}")
            break
        if ip != c.ip:
            errors.append(f"{where}: ip {c.ip:x}, AdaPX {ip:x}")
            break
        ours = flushed(c)
        if ins["name"] == "ADJ_SP" and not traced and code is None:      # elements that become part of the stack
            base = c.unit.s[0].data                    # hold what was there [p.10-86]
            top = c.sp - 2 * (ins["fmt"] in ("01", "111"))
            low = min(before[1], top) - 4
            other.ram[base + low:base + top] = ours[base + low:base + top]
        if ins["name"] == "INSPECT_OBJ" and not traced and code is None:
            at = next(a[3] for a in reversed(c.unit.log) if a[1] and a[4] == 8 and a[5] == 3) - 8
            if (ours[at] ^ other.ram[at]) & 0x3F == 0:                   # the image has Accessed and Altered too
                other.ram[at] = ours[at]
        if ins["name"] == "READ_PRCS_CLOCK" and not traced and code is None:
            # AdaPX adds the time used in the service period, which this project does not count yet (B67)
            for x in c.unit.log:
                if x[1] and x[4] == 4:
                    other.ram[x[3]:x[3] + 4] = ours[x[3]:x[3] + 4]
        if ins["name"] == "READ_PSOR_STATUS" and not traced and code is None:
            for x in c.unit.log:                       # AdaPX counts instructions as its system clock (B80)
                if x[1] and x[4] == 4:
                    other.ram[x[3] + 2:x[3] + 4] = ours[x[3] + 2:x[3] + 4]
        if ins["name"] in gdp_port.NAMES | gdp_switch.NAMES and code is not None and (ins["name"] == "SEND_PRCS" or events & {
                "forwarded", "receiver waiting", "sender released"}):
            kinds["fault of a port operator after it has stored: AdaPX stores nothing then"] += 1
            break
        if code is not None:
            wrong = compare_area(c, ins, ours, other.ram, kinds)
            if wrong is None:
                break
            if wrong:
                errors.append(f"{where}: fault {c.fault}: {wrong}")
                break
            kinds["fault data area compared"] += 1
            # Equal areas from here on, for handlers that read it
            other.ram[AREA:AREA + 48] = ram[AREA:AREA + 48]
        if ins["name"] in gdp_create.NAMES and code is not None and code not in gdp_create.REPAIRABLE:
            a = img.PROCESS + 8                        # B60: AdaPX writes the area after more faults
            if ours[a:a + 8] != other.ram[a:a + 8]:
                kinds["allocation fault area after a fault that no resources repair"] += 1
                other.ram[a:a + 8] = ours[a:a + 8]
        if c.unit.s[0] is not None and c.unit.s[0].data not in READY_CONTEXTS:
            main = c.unit.s[0].data
        if code is None and not traced and any(x[1] and img.PROCESS + 48 <= x[3] < img.PROCESS + 96 for x in c.unit.log):
            kinds["operand written into the running process object"] += 1     # not defined [p.6-3]
            break
        switched = switched or "suspended" in events
        if sent_away and code is None or switcher in ("SEND_PRCS", "DELAY_PRCS"):   # AdaPX keeps its carrier locked (B76)
            for at in CARRIERS:
                other.ram[at:at + 2] = ours[at:at + 2]
        a, b = comparable(ours, main, switched), comparable(other.ram, main, switched)
        if a != b:
            errors.append(f"{where}: {events} memory {[(hex(k), a[k], b[k]) for k in range(len(a)) if a[k] != b[k]][:6]}")
            break
        if switcher:
            names[switcher + " agrees"] += 1
        if c.halted:
            names[ins["name"] + " agrees"] += 1
            break
        if ins["name"] in core.OBJECT and not traced:
            names[ins["name"] + " agrees"] += 1
            for e in events & {"storage given back", "descriptors given back", "call through a refinement", "return"}:
                kinds[e + ", agrees"] += 1
    lib.adapx_destroy(other.state)
    return done


def run(job):
    library, part, count = job
    lib, rng = C.CDLL(library), random.Random(432 + part)
    lib.adapx_create.restype = C.c_void_p
    lib.adapx_destroy.argtypes = [C.c_void_p]
    lib.adapx_port_clock.argtypes, lib.adapx_port_clock.restype = [C.c_void_p], C.c_uint32
    lib.adapx_machine_step.argtypes = [C.c_void_p, C.c_void_p, U32, U32, U32, U32, C.POINTER(U32), C.POINTER(U32)]
    kinds, names, errors, done = collections.Counter(), collections.Counter(), [], 0
    for p in programs.data_faults(rng, part, 4):
        done += run_program(p, lib, kinds, names, errors, 60)
    while done < count:
        seed = rng.getrandbits(32)
        p = programs.Program(random.Random(seed))
        p.grow(60)
        n = len(errors)
        done += run_program(p, lib, kinds, names, errors, 120)
        errors[n:] = [f"seed {seed}: {e}" for e in errors[n:]]
    return done, kinds, names, errors


mc_known = programs.ca.KNOWN


def main():
    library, count = os.path.abspath(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 5000
    with multiprocessing.Pool(4) as pool:
        results = pool.map(run, [(library, s, count) for s in range(4)])
    kinds, names = (sum((r[k] for r in results), collections.Counter()) for k in (1, 2))
    errors = [e for r in results for e in r[3]]
    print("  seen:", ", ".join(f"{k} {v}" for k, v in sorted(kinds.items())))
    missing = [r["mnemonic"] for r in programs.ROWS if not names[r["mnemonic"]]]
    missing += [n for n in sorted(core.OBJECT) if not names[n + " agrees"]]
    print("  operators on objects, completed on both:", ", ".join(f"{n} {names.pop(n + ' agrees', 0)}" for n in sorted(core.OBJECT)))
    print(f"  operators: {len(names)}, least often {min(names.values())}, never {missing}")
    for e in errors[:int(os.environ.get("SHOW", 15))]:
        print("ERROR", e)
    print(f"{sum(r[0] for r in results)} instructions, {len(errors)} errors")
    return bool(errors or missing)


if __name__ == "__main__":
    sys.exit(main())
