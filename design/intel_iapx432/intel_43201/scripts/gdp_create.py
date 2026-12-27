"""Reference model of CREATE OBJECT, CREATE TYPED OBJECT and the two refinement operators. A part
of gdp_core.Core.

Written from 171860-004 pp.9-9, 9-13 to 9-23, 9-59 to 9-68, 10-63, 10-64, 10-72 to 10-77 and 12-4
without the RTL or the microprogram. Rules that the manual leaves open have B numbers of the 43202
ledger. Every check comes before the first store (B46).

Registers of the address unit: S8 TCO or source, S9 the object of a level check, S10 SRO (for the
stack the process object), S11 header of the object table, S12 the new entry, S13 free 8 bytes,
S14 storage claim, S15 physical storage object.
"""
import gdp_address as adr

VALID, DELETE, UNCHECKED = 1 << 0, 1 << 16, 1 << 17
INDICES, ALL_RIGHTS, SOURCE_RIGHTS = 0xFFF0FFF0, 0x000F000E, 0x000C000E
SRO, PSO, SCO, TCO = 9, 10, 11, 14
SOURCE_INVALID, TCO_RIGHTS, SRO_RIGHTS, TYPE_FAULT = 0x0205, 0x0206, 0x0207, 0x0208
CLEAR_SIZE, LENGTHS, REFINE_OVERFLOW, EXHAUSTED = 0x0208, 0x0209, 0x020A, 0x020B
INDEX_OVERFLOW, FRAGMENTED, CLAIM, DELETE_FAULT, RACE, LEVEL_FAULT = 0x020D, 0x020E, 0x020F, 0x0203, 0x0203, 0x0204
NOT_HEADER, NOT_FREE, NOT_SEGMENT, NOT_STORAGE = 0x0044, 0x0040, 0x0046, 0x0057    # [pp.12-29 to 12-32]
CLEAR_LIMIT = 2304                                     # B21
REPAIRABLE = {EXHAUSTED, FRAGMENTED, CLAIM, CLEAR_SIZE}                     # B60
NAMES = {"CREATE_OBJ", "CREATE_TYPED_OBJ", "CREATE_RFN", "CREATE_TYPED_RFN"}


def indices(ad):
    """What a fault of an entry type test names: segment and directory index [p.12-12]."""
    return ad >> 4 & 0xFFF, ad >> 20


class Create:
    # ------------------------------------------------------------- the operators
    def op_create_obj(self, sro, target, lengths):
        self.create_object(sro, target, lengths, 0, 0, 0)

    def op_create_typed_obj(self, sro, word, lengths):
        control, target = word & 0xFFFF, word >> 16
        kind, tdo = self.control(control, 1 << 1)
        self.unit.copied(tdo)
        self.create_object(sro, target, lengths, kind, tdo, control)

    def op_create_rfn(self, sro, word, extent):
        self.refine(sro, word & 0xFFFF, word >> 16, extent, None)

    def op_create_typed_rfn(self, selectors, extent):
        control, sro, target, source = (selectors >> 16 * k & 0xFFFF for k in range(4))
        kind, _ = self.control(control, 1 << 3, tdo=False)
        self.refine(sro, target, source, extent, kind)

    def control(self, selector, right, tdo=True):
        """The type control object: the object type and, for an object, the defining type."""
        unit = self.unit
        ad = unit.select(selector)
        self.qualify(8, ad, TCO)
        if not ad & right:
            raise adr.Fault(TCO_RIGHTS, selector)
        found = unit.part(8, "AP", 0, 4, False) if tdo else 0
        kind = unit.part(8, "DP", 1, 1, False)
        if kind >> 5 > 2 or kind & 31 in (15, *range(17, 32)):
            self.events.add("reserved object type")     # B62
        return kind, found

    # ------------------------------------------------------------ sub-operators
    def qualify(self, s, ad, kind):
        """S[s] := a system object for which refinements are not supported: it needs a storage
        descriptor [pp.9-12, 12-29]."""
        unit = self.unit
        if ad & VALID:
            unit.entry(s, ad)
            if unit.part(s, "DP", 0, 1, False) & 7 == 6:       # a valid refinement descriptor
                raise adr.Fault(NOT_STORAGE, *indices(ad))
        unit.resolve(s, ad, kind=kind)

    def od_allocation(self, selector):
        """OD Allocation [p.10-64]: every check, no store. Returns the SRO AD (0 for the stack),
        the new AD and its level."""
        unit, image = self.unit, 0
        if selector:
            image = unit.select(selector)
            if not image & VALID:
                raise adr.Fault(adr.AD_INVALID, selector)
            if not image & 1 << 1:
                raise adr.Fault(SRO_RIGHTS, selector)
            self.qualify(10, image, SRO)
        else:
            unit.move(10, 4)                           # the process has the same three ADs and level
        header = unit.part(10, "AP", 1, 4, False)
        unit.entry(11, header)
        word = unit.part(11, "DP", 0, 4, False)
        if word & 63 != (4 if selector else 36):       # a header, of a heap or of a stack table
            raise adr.Fault(NOT_HEADER, *indices(header))
        index = word >> 20
        if selector:
            if not index:
                self.exhausted(EXHAUSTED, selector, image)
        else:
            if index >= unit.part(11, "DP", 4, 4, False) >> 4 & 0xFFF:
                self.exhausted(EXHAUSTED, selector, image)
            index += 1
        level = unit.part(10, "DP", 2, 2, False)
        ad = header & 0xFFF00000 | index << 4 | ALL_RIGHTS | VALID
        if level:
            ad &= ~UNCHECKED
        unit.entry(12, ad)
        if selector and unit.part(12, "DP", 0, 4, False) & 31:
            raise adr.Fault(NOT_FREE, *indices(ad))
        return image, ad, level

    def exhausted(self, code, selector, image):
        """A fault that software can repair: the Allocation Fault Area says what to repeat [p.12-4]."""
        self.unit.part(4, "DP", 8, 4, True, image)
        self.unit.part(4, "DP", 12, 2, True, self.destination)
        raise adr.Fault(code, selector)

    def level_check(self, ad, level, selector):
        """Level Check [p.10-63] of an AD against the level of the new object."""
        unit = self.unit
        if ad & VALID and not ad & UNCHECKED:
            unit.resolve(9, ad)
            if unit.s[9].level > level:
                raise adr.Fault(LEVEL_FAULT, selector)

    def destination_check(self, level):
        """The checks of Store AD [p.10-63], before anything is stored."""
        unit, selector = self.unit, self.destination
        old = unit.select(selector, changing=True)
        if level and level > unit.slot[2]:
            raise adr.Fault(LEVEL_FAULT, selector)
        if old & VALID and not old & DELETE:
            raise adr.Fault(DELETE_FAULT, selector)

    def take_entry(self, selector, ad):
        """The header of the object table gives the new entry away."""
        unit = self.unit
        if not selector:
            word = unit.part(11, "DP", 0, 4, False)
            unit.part(11, "DP", 0, 4, True, word & 0xFFFFF | (ad >> 4 & 0xFFF) << 20)
            return
        after = unit.part(12, "DP", 0, 4, False) >> 20
        word = unit.part(11, "DP", 0, 4, False, half=1)
        same = word >> 20 == ad >> 4 & 0xFFF           # B61
        unit.part(11, "DP", 0, 4, True, word & 0xFFFFF | after << 20 if same else word, half=2)
        if not same:
            raise adr.Fault(RACE, selector)

    def publish(self, selector, ad, segment):
        """Store AD into the destination; the context notes what the stack SRO has given away."""
        unit = self.unit
        unit.part(0, "SLOT", 0, 4, True, ad | DELETE)
        if not selector:
            unit.part(0, "AP", 10, 4, True, ad & ~DELETE)
            if segment:
                unit.part(0, "AP", 11, 4, True, ad & ~DELETE)
        unit.flush(True, False)

    def new_descriptor(self, words):
        for k in (3, 2, 1, 0):                         # the valid bit last
            self.unit.part(12, "DP", 4 * k, 4, True, words[k])

    # ------------------------------------------------------------------ objects
    def create_object(self, sro, target, lengths, kind, tdo, control):
        unit = self.unit
        self.destination = target
        data = (lengths & 0xFFFF) + 1 if lengths >> 16 & 1 else 0
        access = 2 * (lengths >> 17) + 2 if lengths >> 17 else 0
        image, ad, level = self.od_allocation(sro)
        self.level_check(tdo, level, control)
        self.destination_check(level)
        content = (access + 7 & ~7) + (data + 7 & ~7)
        total = content + 8
        pso = unit.part(10, "AP", 0, 4, False)
        self.qualify(15, pso, PSO)
        claim = unit.part(10, "AP", 2, 4, False)
        if claim & VALID:
            self.qualify(14, claim, SCO)
        try:
            self.lock(15)
        except adr.Fault as f:
            if f.code == 0x0209:                       # the PSO lock, not a bus error
                raise adr.Fault(f.code, sro) from f
            raise

        def refuse(code):
            unit.part(15, "DP", 0, 2, True, 0)
            if code in REPAIRABLE:
                self.exhausted(code, sro, image)
            raise adr.Fault(code, sro)

        if claim & VALID and unit.part(14, "DP", 0, 4, False) < total:
            refuse(CLAIM)
        first = unit.part(15, "DP", 2, 2, False) & 0xFFF
        index = unit.part(15, "DP", 4, 2, False) & 0xFFF
        size = unit.s[15].data_length
        last = first
        while True:
            if not last or 16 * last + 16 > size:
                refuse(INDEX_OVERFLOW)
            if unit.part(15, "DP", 16 * last + 8, 2, False) & 1:
                break
            last += 1
        if not first <= index <= last:
            refuse(INDEX_OVERFLOW)
        current = index
        while True:
            begin = unit.part(15, "DP", 16 * index, 4, False)
            end = unit.part(15, "DP", 16 * index + 4, 4, False)
            if begin <= end <= adr.LIMIT and end - begin >= total:          # B65
                break
            self.events.add("block too small")
            index = first if index == last else index + 1
            if index == current:
                refuse(FRAGMENTED)
        if unit.part(15, "DP", 16 * index + 8, 2, False) & 2 and content > CLEAR_LIMIT:
            refuse(CLEAR_SIZE)

        try:
            self.take_entry(sro, ad)
        except adr.Fault as f:
            if f.code == RACE:                         # a bus error leaves the lock taken
                unit.part(15, "DP", 0, 2, True, 0)
            raise
        start = begin if sro else end - total
        if sro:
            unit.part(15, "DP", 16 * index, 4, True, begin + total)
        else:
            unit.part(15, "DP", 16 * index + 4, 4, True, start)
        unit.part(15, "DP", 4, 2, True, index)
        if claim & VALID:
            left = unit.part(14, "DP", 0, 4, False, half=1)
            unit.part(14, "DP", 0, 4, True, left - total, half=2)
        unit.part(15, "DP", 0, 2, True, 0)
        unit.set_base(13, start, 8)
        unit.part(13, "DP", 0, 4, True, ad)            # the segment prefix [p.9-4]
        for at in range(start + 8, start + total, 8):
            unit.set_base(13, at, 8)
            unit.part(13, "DP", 0, 8, True, 0)
        fence = start + 8 + (access + 7 & ~7)
        self.new_descriptor([fence << 8 | (0xDF if data else 0xD7),
                             max(data, 1) - 1 | (max(access, 1) - 1) << 16,
                             kind | 0x100 | level << 16, tdo | DELETE])   # Completed is bit 16
        self.publish(sro, ad, True)
        self.events.add("object created from a heap" if sro else "object created from the stack")
        if content > CLEAR_LIMIT:
            self.events.add("large object")

    # -------------------------------------------------------------- refinements
    def refine(self, sro, target, source, extent, kind):
        """kind: the type of a typed refinement, else None."""
        unit = self.unit
        self.destination = target
        ad = unit.select(source)
        if not ad & VALID:
            raise adr.Fault(SOURCE_INVALID, source)
        unit.copied(ad)
        unit.entry(8, ad)
        word = unit.part(8, "DP", 0, 4, False)
        if word & 6 != 6:                              # neither a storage nor a refinement descriptor
            raise adr.Fault(NOT_SEGMENT, *indices(ad))
        second = unit.part(8, "DP", 4, 4, False)
        if word & 1:
            bypass, data_at, access_at = ad & INDICES, 0, 0
            data = (second & 0xFFFF) + 1 if word & 8 else 0
            access = (second >> 16) + 1 if second >> 16 > 2 else 0
        else:
            third = unit.part(8, "DP", 12, 4, False)
            bypass, data_at, access_at = word & INDICES, second >> 16, third & 0xFFFF
            data = (second & 0xFFFF) + 1 if word & 8 else 0
            access = (third >> 16) + 1 if third >> 16 > 2 else 0
        if kind is not None and unit.part(8, "DP", 8, 1, False) != kind:
            raise adr.Fault(TYPE_FAULT, source)
        low, high = extent & 0xFFFFFFFF, extent >> 32
        new_data = (high & 0xFFFF) + 1 if low & 1 else 0
        data_offset, access_offset = high >> 16, low >> 16
        new_access = 2 * (low >> 1 & 0x7FFF) + 2 if low >> 1 & 0x7FFF else 0
        if access_offset & 3 or access_offset + new_access > 0x10000 or new_data and data_offset + new_data > 0x10000:
            raise adr.Fault(LENGTHS, source)
        if new_data and data_offset + new_data > data or access_offset + new_access > access:
            raise adr.Fault(REFINE_OVERFLOW, source)
        if not word & 1:
            self.events.add("refinement of a refinement")
        _, new, level = self.od_allocation(sro)
        self.level_check(ad, level, source)
        self.destination_check(level)
        new = new & ~SOURCE_RIGHTS | ad & SOURCE_RIGHTS
        self.take_entry(sro, new)
        self.new_descriptor([bypass | (14 if new_data else 6),
                             max(new_data, 1) - 1 | (data_at + data_offset & 0xFFFF) << 16,
                             (kind or 0) | 0x100 | level << 16,
                             access_at + access_offset & 0xFFFF | (max(new_access, 1) - 1) << 16])
        self.publish(sro, new, False)
        self.events.add("refinement created from a heap" if sro else "refinement created from the stack")
