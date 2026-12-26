"""Reference model of GDP object addressing (Release 3.2).

It follows 171860-004 pp.3-6 to 3-12, 6-1 to 6-3, 7-13 to 7-28, 9-5 to 9-26 and 12-9 to
12-16, with the field positions of spec/gdp_r32_formats.tsv and the rules of section 3.3 of
spec/spec.md. It is written without the RTL. scripts/check_address.py compares it with the
AdaPX emulator; gen_address_vectors.py makes the tests of the RTL from it.

A memory is any object with get(address, size) and put(address, value, size).
"""
import copy
import os

SPEC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "spec")


def fields():
    out = {}
    with open(os.path.join(SPEC, "gdp_r32_formats.tsv")) as f:
        for line in f:
            c = line.rstrip("\n").split("\t")
            if not line.startswith("#") and c[0] != "structure":
                out.setdefault(c[0], {})[c[2]] = (int(c[3]), int(c[4]))
    return out


FIELDS = fields()


def unpack(structure, word):
    return {n: word >> lsb & (1 << msb - lsb + 1) - 1 for n, (msb, lsb) in FIELDS[structure].items()}


READ, WRITE = 0, 1
AD_INVALID, OD_INVALID, ODD_BASE, ODD_OFFSET, BUS_ERROR = 0x0200, 0x0201, 0x0205, 0x0206, 0x0600
OVERFLOW, MEMORY, NO_READ, NO_WRITE = 4 << 5, 5 << 5, 6 << 5, 7 << 5
ENTRY, OBJECT_TYPE, IN_TABLE = 0x0040, 0x8040, 0x4000
# Kind of access and segment name of types 4 to 7 [pp.12-14, 12-15]
ENVIRONMENT, INTERCONNECT, ACCESS_PART, STACK = 4 << 11, 0x8000 | 6 << 11, 6 << 11, 7 << 11
DIRECTORY_SEGMENT, OBJECT_CACHE, TABLE_CACHE = 0xD, 0xE, 0xF
# Segment name by register, for the data part; the others are reached by an access selector.
SEGMENT = {0: 0xC, 4: 0x7, 5: 0x5, 6: 0x8, 7: 0xD}
CONTEXT, DIRECTORY = 0, 7                              # register numbers
LIMIT = 1 << 24


class Fault(Exception):
    def __init__(self, code, selector=0, displacement=0):
        super().__init__(code, selector, displacement)
        self.code, self.selector, self.displacement = code, selector & 0xFFFF, displacement & 0xFFFF

    def __str__(self):
        return f"{self.code:04x} {self.selector:04x} {self.displacement:04x}"


class Object:
    """A translated access descriptor. Lengths are true lengths; 0 = the part is missing."""
    def __init__(self, **kw):
        self.interconnect = self.refined = False
        self.allocated = self.accessed = self.altered = self.read = self.write = True
        self.entry = self.data = self.access = self.data_length = self.access_length = 0
        self.system_type = self.processor_type = self.level = self.base_level = 0
        self.__dict__.update(kw)

    @property
    def usable(self):
        return self.processor_type in (0, 1)           # all, GDP [p.9-21]


class Cache:
    """Associative, least recently used entry replaced first [pp.6-1, 6-2]."""
    def __init__(self, size):
        self.size, self.items = size, []               # newest first

    def find(self, key):
        for k, item in enumerate(self.items):
            if item[0] == key:
                self.items.insert(0, self.items.pop(k))
                return item[1]
        return None

    def add(self, key, value):
        self.items = [(key, value)] + self.items[:self.size - 1]

    def flush(self):
        self.items = []


class Unit:
    def __init__(self, memory, registers=None, data_entries=8, table_entries=4):
        self.memory, self.registers_space = memory, registers
        self.s = [None] * 16
        self.objects, self.tables = Cache(data_entries), Cache(table_entries)
        self.operands, self.slot = [None] * 4, None
        self.log, self.fail_at, self.accesses = [], None, 0     # fail_at: number of the access with a bus error
        self.intrude = {}                              # number of a read: what another processor has stored there
        self.events = set()                            # what happened, for coverage

    # ------------------------------------------------------------- accesses
    def access(self, write, address, size, value=0, half=0, space=0, modifier=3, limit=OVERFLOW, where=(0, 0)):
        """One bus access. half: 1 and 2 are the halves of a read-modify-write."""
        if address < 0 or address + size > LIMIT:
            raise Fault(limit - OVERFLOW + MEMORY, *where)
        self.accesses += 1
        bad = self.fail_at == self.accesses
        value &= (1 << 8 * size) - 1
        target = self.registers_space if space else self.memory
        if bad:
            self.log.append((space, write, half, address, size, modifier, value if write else 0, 1))
            raise Fault(BUS_ERROR, *where)
        other = not write and self.accesses in self.intrude
        if other:
            target.put(address, self.intrude[self.accesses], size)
        if write:
            target.put(address, value, size)
        else:
            value = target.get(address, size)
        self.log.append((space, write, half, address, size, modifier, value, 2 * other))
        return value

    def change(self, address, bits, where, limit=OVERFLOW):
        """Set bits in a double-byte of a descriptor."""
        old = self.access(READ, address, 2, half=1, where=where, limit=limit)
        self.access(WRITE, address, 2, old | bits, half=2, where=where, limit=limit)

    def mark(self, obj, writing, where):
        """Accessed before the first access, Altered before the first write [pp.9-19, 4-9]."""
        if obj.accessed and (obj.altered or not writing):
            return
        self.change(obj.entry, 0xC0 if writing else 0x80, where)
        self.events.add("altered set" if writing else "accessed set")
        obj.accessed = True
        obj.altered |= bool(writing)

    # ---------------------------------------------------------- translation
    def table(self, directory, where):
        """The object table with this directory index: its base and length."""
        found = self.tables.find(directory)
        self.events.add("table hit" if found else "table miss")
        if found:
            return found
        root = self.s[DIRECTORY]
        if root is None:
            raise Fault(AD_INVALID, *where)
        offset = 16 * directory
        if offset + 16 > root.data_length:
            raise Fault(OVERFLOW | DIRECTORY_SEGMENT, offset, offset)
        at = root.data + offset
        limit = OVERFLOW | DIRECTORY_SEGMENT
        word = self.access(READ, at, 8, where=(offset, offset), limit=limit)
        word |= self.access(READ, at + 8, 8, where=(offset, offset), limit=limit) << 64
        if word & 31 != 31:                            # a refinement is not supported [p.9-12]
            raise Fault(IN_TABLE | ENTRY | 31, *where)
        d = unpack("storage_descriptor", word)
        if d["system_type"] != 1 or d["processor_type"] > 1:
            raise Fault(IN_TABLE | OBJECT_TYPE | 1, *where)
        if not (d["accessed"] and d["altered"]):       # B33
            self.change(at, 0xC0, where)
            self.events.add("table marked")
        found = (d["base_address"], d["dp_length"] + 1)
        self.tables.add(directory, found)
        return found

    def place(self, directory, segment):
        """Address of an object descriptor, and the place that its faults name."""
        base, length = self.table(directory, (segment, directory))
        offset, where = 16 * segment, (directory << 4, segment << 4)
        if offset + 16 > length:
            raise Fault(OVERFLOW | TABLE_CACHE, *where)
        return base + offset, where

    def descriptor(self, directory, segment, only=None):
        """Address and value of an object descriptor."""
        at, where = self.place(directory, segment)
        limit = OVERFLOW | TABLE_CACHE
        if only:                                       # change one double-byte of it
            self.change(at + 8, only, where, limit)
            return None
        word = self.access(READ, at, 8, where=where, limit=limit)
        return at, word | self.access(READ, at + 8, 8, where=where, limit=limit) << 64

    def translate(self, ad, operand=False, base=False, interconnect=False, selector=0):
        """operand: for a data operand, which needs a data part. base: go through a refinement.
        interconnect: only an interconnect descriptor will do."""
        where = (ad["segment_index"], ad["directory_index"])
        at, word = self.descriptor(ad["directory_index"], ad["segment_index"])
        kind = word & 3
        if not operand and not word & 4:               # OD Valid; also a free entry
            raise Fault(OD_INVALID, *where)
        if interconnect and word & 31 != 12:
            raise Fault(ENTRY | 12, *where)
        if not operand and word & 31 == 12:
            d = unpack("interconnect_descriptor", word)
            return Object(interconnect=True, entry=at, data=d["base_address"], data_length=d["length"] + 1,
                          level=d["level"], base_level=d["level"])
        if kind == 3:
            if operand and word & 31 != 31:
                raise Fault(ENTRY | 31, *where)
            return self.storage(at, word)
        if kind != 2:
            raise Fault(ENTRY | (31 if operand else 23), *where)

        r = unpack("refinement_descriptor", word)
        if operand and word & 15 != 14:
            raise Fault(ENTRY | 14, *where)
        self.events.add("refinement")
        where = (r["bypass_segment_index"], r["bypass_directory_index"])
        at, word = self.descriptor(r["bypass_directory_index"], r["bypass_segment_index"])
        if not operand and not word & 4:
            raise Fault(OD_INVALID, *where)
        if word & 3 != 3 or (operand and word & 31 != 31):
            raise Fault(ENTRY | (31 if operand else 23), *where)
        o = self.storage(at, word)
        if base:
            return o
        # The visible parts must lie inside the base object (B34).
        if r["dp_valid"] and r["dp_offset"] + r["dp_length"] + 1 > o.data_length:
            raise Fault(OVERFLOW | OBJECT_CACHE, selector, r["dp_offset"])
        ap = r["ap_length"] + 1 if r["ap_length"] > 2 else 0
        if ap and not operand and r["ap_offset"] + ap > o.access_length:
            raise Fault(ACCESS_PART | OVERFLOW | OBJECT_CACHE, selector, r["ap_offset"])
        base_type = o.processor_type
        o.refined, o.data, o.access = True, o.data + r["dp_offset"], o.access - r["ap_offset"]
        o.data_length, o.access_length = r["dp_length"] + 1 if r["dp_valid"] else 0, ap
        o.system_type, o.level = r["system_type"], r["level"]
        o.processor_type = r["processor_type"] if base_type < 2 else base_type
        return o

    @staticmethod
    def storage(at, word):
        d = unpack("storage_descriptor", word)
        return Object(entry=at, data=d["base_address"], access=d["base_address"],
                      data_length=d["dp_length"] + 1 if d["dp_valid"] else 0,
                      access_length=d["ap_length"] + 1 if d["ap_length"] > 2 else 0,
                      allocated=bool(d["allocated"]), accessed=bool(d["accessed"]), altered=bool(d["altered"]),
                      system_type=d["system_type"], processor_type=d["processor_type"],
                      level=d["level"], base_level=d["level"])

    # ------------------------------------------------------------ operations
    def set_base(self, d, base, length):
        """A register from a physical address, for the initial directory [p.6-8]."""
        self.s[d] = Object(data=base, data_length=length, access=base)

    def resolve(self, d, ad, kind=None, base=False, interconnect=False, selector=0, displacement=0):
        """S[d] := object of an access descriptor. After a fault S[d] is unchanged."""
        a = unpack("access_descriptor", ad)
        if not a["access_valid"]:
            raise Fault(AD_INVALID, selector, displacement)
        o = self.translate(a, base=base, interconnect=interconnect, selector=selector)
        if kind is not None and (o.interconnect or o.system_type != kind):
            raise Fault(OBJECT_TYPE | kind, a["segment_index"], a["directory_index"])
        o.read, o.write = bool(a["read_rights"]), bool(a["write_rights"])
        self.s[d] = o

    def entry(self, d, ad):
        """S[d] := the 16 bytes of the object descriptor itself. What they say is not checked."""
        a = unpack("access_descriptor", ad)
        if not a["access_valid"]:
            raise Fault(AD_INVALID)
        at, where = self.place(a["directory_index"], a["segment_index"])
        if at + 16 > LIMIT:
            raise Fault(MEMORY | TABLE_CACHE, *where)
        self.set_base(d, at, 16)

    def move(self, d, s):
        """S[d] := S[s]. From then on each has its own notes about Accessed and Altered."""
        self.s[d] = copy.copy(self.s[s])

    def select(self, selector, changing=False):
        """SLOT := place of the access descriptor that an access selector names."""
        self.slot = None
        self.slot, value = self.environment(selector, changing)
        return value

    def environment(self, selector, changing, displacement=0):
        """The access descriptor that an access selector names [pp.3-6, 3-7]."""
        env, index, where = selector & 3, selector >> 2, (selector, displacement)
        o, write = self.s[env], 0x4000 if changing else 0
        if o is None:
            raise Fault(AD_INVALID, *where)
        if env and not o.read:
            raise Fault(ENVIRONMENT | NO_READ, *where)
        if env and changing and not o.write:
            raise Fault(write | ENVIRONMENT | NO_WRITE, *where)
        if not o.allocated or o.interconnect:
            raise Fault(OD_INVALID, *where)
        if not o.usable:
            raise Fault(OBJECT_TYPE, *where)
        part = write | (ENVIRONMENT if env else ACCESS_PART)
        if 4 * index + 4 > o.access_length:
            raise Fault(part | OVERFLOW, *where)
        at = o.access - 4 * (index + 1)
        if at < 0 or at + 4 > LIMIT:
            raise Fault(part | MEMORY, *where)
        self.mark(o, changing, where)
        value = self.access(READ, at, 4, modifier=3 if env else 2, where=where)
        return (at, changing, o.base_level, 3 if env else 2), value

    def form(self, n, selector, displacement, size, writing, reading=False):
        """Operand n := physical address of a data operand, after every check."""
        self.operands[n] = None
        where = (selector, displacement)
        ad = unpack("access_descriptor", self.environment(selector, False, displacement)[1])
        if not ad["access_valid"]:
            raise Fault(AD_INVALID, *where)
        if (reading or not writing) and not ad["read_rights"]:
            raise Fault(ENVIRONMENT | NO_READ, *where)
        if writing and not ad["write_rights"]:
            raise Fault(0x4000 | ENVIRONMENT | NO_WRITE, *where)
        key = ad["directory_index"], ad["segment_index"]
        o = self.objects.find(key)
        self.events.add("object hit" if o else "object miss")
        if o is None:
            o = self.translate(ad, operand=True, selector=selector)
            if not o.usable:
                raise Fault(OBJECT_TYPE, ad["segment_index"], ad["directory_index"])
            self.objects.add(key, o)
        part = ENVIRONMENT | (0x4000 if writing and not reading else 0)     # the read comes first
        if displacement + size > o.data_length:
            raise Fault(part | OVERFLOW, *where)
        if o.data + displacement + size > LIMIT:
            raise Fault(part | MEMORY, *where)
        self.mark(o, writing, where)
        self.operands[n] = (o.data + displacement, size, writing, reading or not writing)
        return o.data + displacement

    def formed(self, n, writing):
        """Without a formed operand of this kind there is no access."""
        o = self.operands[n]
        return o and (o[2] if writing else o[3])

    def get(self, n, half=0, where=(0, 0)):
        if not self.formed(n, half):
            return 0
        at, size, _, _ = self.operands[n]
        return self.access(READ, at, size, half=half, where=where)

    def put(self, n, value, half=0, where=(0, 0)):
        if not self.formed(n, True):
            return
        at, size, _, _ = self.operands[n]
        self.access(WRITE, at, size, value, half=half, where=where)

    def part(self, s, part, offset, size, writing, value=0, half=0, selector=0, use=None):
        """Read or write through a register. part: DP, AP (offset in descriptors), SLOT, ICT.
        use: "stack" for the operand stack in the data part of S0, "code" for instructions in S6."""
        changing = bool(writing or half)
        write = 0x4000 if changing else 0
        if part == "SLOT":
            if self.slot is None:
                raise Fault(AD_INVALID, selector, offset)
            at, allowed, _, modifier = self.slot
            if changing and not allowed:
                raise Fault(0x4000 | ENVIRONMENT | NO_WRITE, selector, offset)
            return self.access(int(writing), at, 4, value, half, modifier=modifier,
                               where=(selector, offset))
        o, where = self.s[s], (selector, 4 * offset if part == "AP" else offset)
        modifier = 2 if s == CONTEXT else 3
        if o is None:
            raise Fault(AD_INVALID, *where)
        if part == "ICT":
            if not o.interconnect:
                raise Fault(ENTRY | 12, *where)
            if offset & 1:
                raise Fault(ODD_OFFSET, *where)
            if o.data & 1:
                raise Fault(ODD_BASE, *where)
            if not (o.write if changing else o.read):
                raise Fault(write | INTERCONNECT | (NO_WRITE if changing else NO_READ), *where)
            size, name, start, length = 2, write | INTERCONNECT, o.data + offset, o.data_length
            end = offset + 2
        elif part == "DP":
            if o.interconnect or not o.allocated or not o.data_length:
                raise Fault(ENTRY | (14 if o.refined and o.allocated else 31), *where)
            if not o.usable:
                raise Fault(OBJECT_TYPE, *where)
            name = write | (SEGMENT[s] if s in SEGMENT else ENVIRONMENT)
            if use == "stack":
                name, modifier = write | STACK, 1
            elif use == "code":
                modifier = 0
            start, length, end = o.data + offset, o.data_length, offset + size
        else:
            if o.interconnect or not o.allocated:
                raise Fault(ENTRY | 23, *where)
            if not o.usable:
                raise Fault(OBJECT_TYPE, *where)
            name = write | (ACCESS_PART | (0 if s == CONTEXT else SEGMENT[s]) if s in SEGMENT else ENVIRONMENT)
            size, start, length, end = 4, o.access - 4 * (offset + 1), o.access_length, 4 * offset + 4
        if end > length:
            raise Fault(name | OVERFLOW, *where)
        if start < 0 or start + size > LIMIT:
            raise Fault(name | MEMORY, *where)
        if part != "ICT" and not (half and writing):
            self.mark(o, changing, where)
        return self.access(int(writing), start, size, value, half, space=int(part == "ICT"), modifier=modifier,
                           where=where)

    def copied(self, ad):
        """Set Copied [p.10-63]: bit 72 of the object's own descriptor."""
        a = unpack("access_descriptor", ad)
        if a["access_valid"]:
            self.descriptor(a["directory_index"], a["segment_index"], only=1 << 8)

    def flush(self, objects, tables):
        if objects:
            self.objects.flush()
        if tables:
            self.tables.flush()


def effective(unit, ref, size, pop):
    """Access selector and displacement of a data reference [pp.7-9 to 7-20].

    ref: mode 0 to 3, selector (value, "stack" or (selector, displacement)), direct value,
    base and index: None, "stack", ("same", displacement) or (selector, displacement).
    pop(): next stack element.
    """
    mode, selection, direct, base, index = ref
    parts = {}
    for name, p in (("base", base), ("index", index), ("selector", selection)):
        if p == "stack":
            parts[name] = pop()

    def value(name, p, same):
        if p is None or isinstance(p, int):
            return p or 0
        if p == "stack":
            return parts[name]
        where = same if p[0] == "same" else p[0], p[1]
        unit.form(0, *where, 2, False)
        return unit.get(0, where=where)
    selector = value("selector", selection, None)
    b, i = value("base", base, selector), value("index", index, selector)
    scale = 16 if size == 10 else size                 # [p.7-14]
    return selector, direct + b + i * scale & 0xFFFF   # modulo 2**16 [pp.7-14, 7-15]


def reference(unit, n, ref, size, writing, pop):
    """Form the address of a data reference."""
    return unit.form(n, *effective(unit, ref, size, pop), size, writing)
