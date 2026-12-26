"""Reference model of the operators on locks, storage and the interconnect. A part of gdp_core.Core.

Written from 171860-004 pp.9-9, 10-63, 10-80 to 10-82, 10-104, 10-105 and 12-29 to 12-34 without
the RTL or the microprogram. Rules that the manual leaves open have B numbers of the 43202 ledger.
"""
import gdp_address as adr

VALID, READ_RIGHT, WRITE_RIGHT = 1 << 0, 1 << 18, 1 << 19
REPRESENTATION, LOCK_ID, OFFSET_OVERFLOW = 0x0206, 0x0209, 0x0001          # [p.12-11]
NO_ROOM = 0x4000 | adr.ENVIRONMENT | adr.OVERFLOW
NO_READ, NO_WRITE = adr.ENVIRONMENT | adr.NO_READ, 0x4000 | adr.ENVIRONMENT | adr.NO_WRITE
PROCESS_ID = 32                                        # process object, data part [p.9-42]
LONG_TERM = 2                                          # lock status [p.9-9]
RETRIES = 32                                           # [p.10-63]
LOCKS = {"LOCK_OBJ", "UNLOCK_OBJ"}
ATOMIC = {"INDIV_ADD_SO", "INDIV_ADD_O", "INDIV_INS_SO", "INDIV_INS_O"}
NAMES = LOCKS | ATOMIC | {"BLK_MOV", "MOV_TO_ICT", "MOV_FM_ICT"}


class Storage:
    # ------------------------------------------------------------------- locks
    def lockable(self, selector, at):
        """S8 := the object of an access descriptor with read and write rights (B55). Returns the
        lock word of the current process."""
        unit = self.unit
        ad = unit.select(selector)
        if not ad & VALID:
            raise adr.Fault(adr.AD_INVALID, selector, at)
        if ad & (READ_RIGHT | WRITE_RIGHT) != READ_RIGHT | WRITE_RIGHT:
            raise adr.Fault(REPRESENTATION, selector, at)
        unit.resolve(8, ad)
        return unit.part(4, "DP", PROCESS_ID, 2, False) | LONG_TERM

    def op_lock_obj(self, selector, at):
        """Object Locking [p.10-63] with a long-term software lock [p.10-80]."""
        unit, word = self.unit, self.lockable(selector, at)
        for _ in range(RETRIES + 1):
            old = unit.part(8, "DP", at, 2, False, half=1, selector=selector)
            free = not old & 3
            unit.part(8, "DP", at, 2, True, word if free else old, half=2, selector=selector)
            if free:
                return 1
            self.events.add("object lock taken")
        self.events.add("object lock refused")
        return 0

    def op_unlock_obj(self, selector, at):
        unit, word = self.unit, self.lockable(selector, at)
        old = unit.part(8, "DP", at, 2, False, half=1, selector=selector)
        mine = old == word
        unit.part(8, "DP", at, 2, True, 0 if mine else old, half=2, selector=selector)
        if not mine:
            raise adr.Fault(LOCK_ID, selector, at)

    # ------------------------------------------------------------ interconnect
    def op_mov_to_ict(self, selector, at, value):
        self.unit.resolve(8, self.unit.select(selector), interconnect=True)
        self.unit.part(8, "ICT", at, 2, True, value, selector=selector)

    def op_mov_fm_ict(self, selector, at):
        self.unit.resolve(8, self.unit.select(selector), interconnect=True)
        return self.unit.part(8, "ICT", at, 2, False, selector=selector)

    # -------------------------------------------------------------- block move
    def op_blk_mov(self, target, source, count):
        """[p.10-105], B20 and B56: the top units of the region, from high displacements down."""
        unit = self.unit
        top = count & ~7                               # of the highest unit in the region
        places = [(word & 0xFFFF, word >> 16) for word in (target, source)]
        for selector, at in places:                    # the region ends inside 64K bytes
            if at + top + 8 > 0x10000:
                raise adr.Fault(OFFSET_OVERFLOW, selector, at)
        ads = []
        for (selector, at), right, code in zip(places, (WRITE_RIGHT, READ_RIGHT), (NO_WRITE, NO_READ)):
            ad = unit.select(selector)
            if not ad & VALID:
                raise adr.Fault(adr.AD_INVALID, selector, at)
            if not ad & right:
                raise adr.Fault(code, selector, at)
            ads.append(ad)
        unit.resolve(9, ads[0])
        unit.resolve(8, ads[1])
        (into, to), (out_of, start) = places
        length = unit.s[9].data_length                 # the destination, before anything is moved
        if length and to + top + 8 > length:
            raise adr.Fault(NO_ROOM, into, to)
        units = (count >> 3 & 255) + 1
        for k in range(units):
            offset = top - 8 * k
            value = unit.part(8, "DP", start + offset, 8, False, selector=out_of)
            unit.part(9, "DP", to + offset, 8, True, value, selector=into)
        if units > 32:
            self.events.add("long block")
        if count >> 3 > 255:
            self.events.add("region beyond one move")

    # ------------------------------------------------------ indivisible operators
    def atomic(self, name, operands, n, stacked, size):
        """One read-modify-write of the last operand [pp.10-81, 10-82]; the old value is pushed.
        The room for it has been checked before the read (B57)."""
        old = operands[-1]
        if name.startswith("INDIV_ADD"):
            new = operands[0] + old & (1 << 8 * size) - 1
        else:
            new = model.execute(name[len("INDIV_"):], operands, self.fpu)
        if stacked:
            self.push(size, new)
        else:
            self.unit.put(n, new, half=2, where=self.where[n])
        self.push(size, old)


import gdp_model as model                              # noqa: E402
