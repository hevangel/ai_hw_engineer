"""Runs a microprogram (gdp_uasm.py) on a memory image, one operator at a time.

It models what the 43202 does for each microinstruction and records every memory
access, so that the rules of intel_43202/spec/memory_accesses.md can be checked.
Not modelled: timing, data operators, wide operands, interconnect accesses, refinements,
the marks of object tables
and the address forming of operands (they are given to run()). The address unit itself is
checked against intel_43202/scripts/gdp_address.py.
"""
import gdp_image as img
import gdp_uasm as uasm

SIZES = {0: 1, 1: 2, 2: 4}
DP, AP, SLOT, ICT = range(4)
READ, WRITE = 1 << 18, 1 << 19


# Names of the segments behind S registers; the others count as access environment (B31)
SEGMENTS = {0: ("DP", 12), 4: ("DP", 7), 5: ("DP", 5), 6: ("DP", 8), 7: ("DP", 13)}


def access_fault(kind, access, writing=False, segment=0):
    """Codes of types 4 to 7 (43202 specification, section 5)."""
    tttt = {"overflow": 4, "read": 6, "write": 7}[kind]
    aaa = {"DP": 0, "ENV": 4, "AP": 6}[access]
    return int(writing) << 14 | aaa << 11 | tttt << 5 | segment


class Fault(Exception):
    def __init__(self, code, why=""):
        super().__init__(f"{code:04x} {why}")
        self.code = code


class Object:
    """What the 43202 holds of a translated AD."""
    def __init__(self, fence, dp, ap, kind, level, entry, access):
        self.fence, self.dp, self.ap, self.kind, self.level = fence, dp, ap, kind, level
        self.entry, self.access = entry, access


class Processor:
    def __init__(self, image, assembler=None):
        self.image, self.asm = image, assembler or uasm.Assembler()
        self.log, self.w, self.s = [], [0] * 16, [None] * 16
        self.slot, self.slot_level, self.cond, self.waits, self.locked = None, 0, False, 0, None
        self.other = None                              # called while waiting: another processor
        faults = self.asm.faults
        self.f = lambda name: faults[name]
        self.s[0] = self.translate(image.context)
        self.sp = image.get(img.CONTEXT + 2, 2)
        self.special = {5: image.get(img.PROCESS + 32, 2)}

    # ------------------------------------------------------------- memory
    def read(self, address, size, kind="read", tag=""):
        if self.locked is not None:
            raise AssertionError("access inside a read-modify-write")
        self.log.append((kind, address, size, tag))
        if kind == "rmw read":
            self.locked = (address, size)
        return self.image.get(address, size)

    def write(self, address, size, value, kind="write", tag=""):
        expect = (address, size) if kind == "rmw write" else None
        if self.locked != expect:
            raise AssertionError("read-modify-write not paired")
        self.locked = None
        self.log.append((kind, address, size, tag))
        self.image.put(address, value & (1 << 8 * size) - 1, size)

    # -------------------------------------------------------- translation
    def entry(self, image_ad):
        directory, segment = image_ad >> 20, image_ad >> 4 & 0xFFF
        if directory != img.TABLE:                     # the directory holds one usable table here
            raise Fault(self.f("Access Path Object Descriptor Validity Faults"), "object table")
        return img.OBJECTS + 16 * segment

    def translate(self, image_ad, base=False):
        if not image_ad & 1:
            raise Fault(self.f("Access Descriptor Validity"))
        at = self.entry(image_ad)
        low, high = self.read(at, 8, tag="descriptor"), self.read(at + 8, 8, tag="descriptor")
        if low & 7 != 7:
            raise Fault(self.f("Object Descriptor"), "only storage descriptors are modelled")
        ap = (low >> 48) + 1
        return Object(low >> 8 & 0xFFFFFF, (low >> 32 & 0xFFFF) + 1 if low & 8 else 0, ap if ap > 3 else 0,
                      high & 31, high >> 16 & 0xFFFF, at, image_ad)

    def mark(self, obj, writing):
        """Accessed before the first access, Altered before the first write."""
        want = 0xC0 if writing else 0x80
        old = self.image.get(obj.entry, 2)
        if old & want != want:
            self.read(obj.entry, 2, "rmw read", "mark")
            self.write(obj.entry, 2, old | want, "rmw write", "mark")

    def select(self, selector, changing):
        env, index = selector & 3, selector >> 2 & 0x3FFF
        scope = self.s[0]
        if env:
            env_ad = self.image.get(img.CONTEXT - 4 * (5 + env), 4)    # context cache
            if not env_ad & 1:
                raise Fault(self.f("Access Descriptor Validity"))
            if not env_ad & READ:                      # a change reads the old AD first
                raise Fault(access_fault("read", "ENV"))
            if changing and not env_ad & WRITE:
                raise Fault(access_fault("write", "ENV", True))
            scope = self.translate(env_ad)
        if 4 * index + 4 > scope.ap:
            raise Fault(access_fault("overflow", "ENV" if env else "AP", changing))
        self.mark(scope, changing)
        self.slot, self.slot_level = scope.fence - 4 * (index + 1), scope.level
        return self.read(self.slot, 4, tag="AD")

    def address(self, f, size, writing):
        part = f["p"]
        if part == SLOT:
            return self.slot
        obj, offset = self.s[f["s"]], f["o"] if "o" in f else self.w[f["i"]] & 0xFFFF
        if part == AP:
            if 4 * offset + 4 > obj.ap:
                name = SEGMENTS.get(f["s"], ("ENV", 0))
                raise Fault(access_fault("overflow", "AP" if name[0] == "DP" else "ENV", writing,
                                         name[1] if f["s"] else 0))
            return obj.fence - 4 * (offset + 1)
        if offset + size > obj.dp:
            # ASSUMPTION B31: an object reached by an access selector counts as access environment
            name = SEGMENTS.get(f["s"], ("ENV", 0))
            raise Fault(access_fault("overflow", name[0], writing, name[1]))
        self.mark(obj, writing)
        return obj.fence + offset

    # ---------------------------------------------------------- operands
    def operand(self, n, write=None, kind="read"):
        where, size = self.operands[n]
        if write is None:
            if where == "stack":
                self.sp -= max(size, 2)
                return self.read(img.CONTEXT + self.sp, size, kind, "stack")
            return self.read(where, size, kind, "operand")
        if where == "stack":
            self.write(img.CONTEXT + self.sp, size, write, kind, "stack")
            self.sp += max(size, 2)
        else:
            self.write(where, size, write, kind, "operand")
        return None

    def run(self, rom, at, operands, limit=20000):
        """operands: (address or "stack", bytes) in order. Fetches all but the last one."""
        self.operands = {i + 1: o for i, o in enumerate(operands)}
        for n in range(1, len(operands)):
            v = self.operand(n)
            self.w[2 * n - 2], self.w[2 * n - 1] = v & 0xFFFFFFFF, v >> 32
        returns, w, m = [], self.w, 0xFFFFFFFF
        for _ in range(limit):
            name, f, words = self.asm.decode(rom, at)
            at += words
            d, s = f.get("d", 0), f.get("s", 0)
            holds = {0: True, 1: self.cond, 2: not self.cond}.get(f.get("c"), False)
            if name == "END":
                return
            if name == "RET":
                at = returns.pop()
            elif name in ("JMP", "CALL"):
                if name == "CALL":
                    returns.append(at)
                at = f["a"]
            elif name == "BC":
                if holds:
                    at += f["o"] - 256 if f["o"] > 127 else f["o"]
            elif name == "FAULT":
                if holds:
                    raise Fault(f["f"])
            elif name in ("LIT", "LIT16"):
                w[d] = f["i"]
            elif name == "LITH":
                w[d] = w[d] & 0xFFFF | f["i"] << 16
            elif name in ("MOV", "ADD", "SUB", "AND", "OR", "XOR", "BIC"):
                a, b = w[d], w[s]
                w[d] = {"MOV": b, "ADD": a + b, "SUB": a - b, "AND": a & b, "OR": a | b, "XOR": a ^ b,
                        "BIC": a & ~b}[name] & m
            elif name in ("TEQ", "TLTU", "TLTS"):
                a, b = w[d], w[s]
                if name == "TLTS":
                    a, b = a ^ 1 << 31, b ^ 1 << 31
                self.cond = a == b if name == "TEQ" else a < b
            elif name == "TZ":
                self.cond = w[s] == 0
            elif name == "TBIT":
                self.cond = bool(w[s] >> f["b"] & 1)
            elif name in ("EXT", "INS"):
                field = (2 << f["w"]) - 1
                w[d] = w[s] >> f["l"] & field if name == "EXT" else \
                    (w[d] & ~(field << f["l"]) | (w[s] & field) << f["l"]) & m
            elif name[:2] in ("LD", "ST") and "p" in f:
                size, writing = SIZES[f["z"]], name[:2] == "ST"
                kind = ("rmw " if name[2:3] in ("L", "U") else "") + ("write" if writing else "read")
                a = self.address(f, size, writing or kind == "rmw read")
                if writing:
                    self.write(a, size, w[d], kind)
                else:
                    w[d] = self.read(a, size, kind)
            elif name == "SEL":
                w[d] = self.select(w[s], f["w"])
            elif name == "RES":
                self.s[d] = self.translate(w[s], f["f"])
                if f["k"] and self.s[d].kind != f["t"]:
                    raise Fault(2 << 5 | 1 << 9 | f["t"], "type")
            elif name == "LVL":
                w[d] = self.s[s].level
            elif name == "SLVL":
                w[d] = self.slot_level
            elif name == "COP":
                if w[s] & 1:
                    a = self.entry(w[s]) + 8
                    v = self.read(a, 2, "rmw read", "copied")
                    self.write(a, 2, v | 1 << 8, "rmw write", "copied")
            elif name in ("GET", "GETL"):
                w[d] = self.operand(f["n"], kind="rmw read" if name == "GETL" else "read")
            elif name in ("PUT", "PUTU"):
                self.operand(f["n"], w[d], "rmw write" if name == "PUTU" else "write")
            elif name == "RDS":
                w[d] = self.special[f["p"]]
            elif name == "PUSH":
                size = SIZES[f["z"]]
                self.write(img.CONTEXT + self.sp, size, w[d], tag="stack")
                self.sp += size
            elif name == "WAIT":
                self.waits += 4 * f["n"]
                if self.other:
                    self.other(self)
            else:
                raise NotImplementedError(name)
        raise AssertionError("microprogram does not end")
