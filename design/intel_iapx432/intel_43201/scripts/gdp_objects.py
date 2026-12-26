"""Reference model of object operators: access descriptors, rights, inspection, environments,
CALL and RETURN. A part of gdp_core.Core.

Written from 171860-004 pp.9-35 to 9-50, 9-62 to 9-68, 10-63 to 10-71, 10-78, 10-79, 10-83 to 10-88
and 12-35 to 12-37 without the RTL or the microprogram. Rules that the manual leaves open have B
numbers of the 43202 ledger. Order of the accesses: 43202 spec/memory_accesses.md.

Registers of the address unit: S0 context, S1 to S3 environments, S4 process, S5 processor, S6
instruction object. S8 to S15 are scratch; a new context enters S0 to S6 after the last store.
"""
import gdp_address as adr

VALID, RETURN, CALL, TRACE_RIGHT, AMPLIFY = 1 << 0, 1 << 1, 1 << 1, 1 << 2, 1 << 2
DELETE, UNCHECKED, WRITE = 1 << 16, 1 << 17, 1 << 19
RIGHTS, INDICES = 0x000F000E, 0xFFF0FFF0
DOMAIN, INSTRUCTIONS, CONTEXT, PSO, TCO = 2, 3, 4, 10, 14             # system types [p.9-22]
RETURN_FAULT, DELETE_FAULT, RACE_FAULT, LEVEL_FAULT = 0x0004, 0x0203, 0x0203, 0x0204
PATH_INVALID, SOURCE_INVALID, CALL_RIGHTS, SIZE_FAULT = 0x0205, 0x0205, 0x0205, 0x0206
TCO_RIGHTS, CONTEXT_RIGHTS, TYPE_FAULT, PSO_LOCK = 0x0206, 0x0207, 0x0208, 0x0209
DISPLACEMENT, DOMAIN_INDEX = 0x0400, 0x0202
UNDERFLOW, STACK_OVERFLOW = adr.STACK | adr.OVERFLOW, 0x4000 | adr.STACK | adr.OVERFLOW
LEVEL, SIZES, ENTERED, MAX_LEVEL = 2, 4, 26, 0xFFFF    # process object, data part [pp.9-37 to 9-43]
FLOW = 2                                               # trace mode
RETRIES = 32                                           # [p.10-63]


class Objects:
    # ------------------------------------------------------------ sub-operators
    def store_ad(self, ad, selector):
        """Store AD [p.10-63]."""
        unit = self.unit
        old = unit.select(selector, changing=True)
        if ad & VALID and not ad & UNCHECKED:
            unit.resolve(8, ad)
            if unit.s[8].level > unit.slot[2]:
                raise adr.Fault(LEVEL_FAULT, selector)
        if old & VALID and not old & DELETE:
            raise adr.Fault(DELETE_FAULT, selector)
        unit.part(0, "SLOT", 0, 4, True, ad | DELETE if ad & VALID else ad)

    def domain_entry(self, s, index):
        """An access descriptor out of a domain."""
        try:
            return self.unit.part(s, "AP", index, 4, False)
        except adr.Fault as f:
            if f.code >> 5 & 15 == adr.OVERFLOW >> 5:
                f.code = DOMAIN_INDEX
            raise

    def base_of(self, ad):
        """S10 := descriptor of the object, or of the base object of a refinement. Returns the AD of
        that object, with the rights of the first, and the offset of the access part."""
        unit = self.unit
        unit.entry(10, ad)
        low = unit.part(10, "DP", 0, 4, False)
        if low & 3 != 2:
            return ad, 0
        offset = unit.part(10, "DP", 12, 2, False)
        ad = low & INDICES | ad & ~INDICES
        unit.entry(10, ad)
        return ad, offset

    # ------------------------------------------- access descriptors and rights
    def op_copy_ad(self, source, target):
        ad = self.unit.select(source)
        self.unit.copied(ad)
        self.store_ad(ad, target)

    def op_null_ad(self, target):
        self.store_ad(0, target)

    def op_mov_to_edv(self, value, target):
        self.store_ad(value & ~VALID, target)

    def op_copy_prcs_globals(self, target):
        ad = self.unit.part(4, "AP", 4, 4, False)
        self.unit.copied(ad)
        self.store_ad(ad, target)

    def op_restrict_rights(self, mask, target):
        ad = self.unit.select(target, changing=True)
        if ad & VALID and ad & DELETE:
            self.unit.part(0, "SLOT", 0, 4, True, ad & ~(mask & RIGHTS))

    def op_amplify_rights(self, control, target):
        unit = self.unit
        ad = unit.select(target, changing=True)
        if not ad & VALID:
            return
        tco = unit.select(control)
        unit.resolve(8, tco, kind=TCO)
        if not tco & AMPLIFY:
            raise adr.Fault(TCO_RIGHTS, control)
        word = unit.part(8, "DP", 0, 4, False)
        if word >> 4 & 1:                              # type test
            unit.resolve(9, ad)
            unit.entry(10, ad)
            if unit.part(10, "DP", 8, 1, False) != word >> 8 & 0xFF:
                raise adr.Fault(TYPE_FAULT, target)
            if word & 1:                               # user dynamic type
                self.events.add("dynamic type")
                self.base_of(ad)
                found, wanted = unit.part(10, "DP", 12, 4, False), unit.part(8, "AP", 0, 4, False)
                if (found ^ wanted) & (INDICES | VALID):                  # B49
                    raise adr.Fault(TYPE_FAULT, target)
        unit.select(target, changing=True)
        now = unit.part(0, "SLOT", 0, 4, False, half=1)
        same = now == ad
        unit.part(0, "SLOT", 0, 4, True, ad | word & RIGHTS if same else now, half=2)
        if not same:
            raise adr.Fault(RACE_FAULT, target)

    def op_retrieve_type_def(self, source, target):
        unit = self.unit
        ad = unit.select(source)
        if not ad & VALID:
            raise adr.Fault(SOURCE_INVALID, source)
        unit.resolve(8, ad)
        unit.entry(10, ad)
        if unit.part(10, "DP", 8, 1, False) & 31 == 0:                    # generic
            ad = unit.part(5, "AP", 10, 4, False)
        else:
            self.base_of(ad)
            ad = unit.part(10, "DP", 12, 4, False)
        unit.copied(ad)
        self.store_ad(ad, target)

    # -------------------------------------------------------------- inspection
    def op_inspect_ad(self, source):
        return self.unit.select(source)

    op_mov_fm_edv = op_inspect_ad                      # the same opcode (A2)

    def op_eql_access(self, first, second):
        a, b = self.unit.select(first), self.unit.select(second)
        return int((a ^ b) & (INDICES | VALID if a & VALID else VALID) == 0)

    def op_inspect_obj(self, source, target):
        unit, selector, at = self.unit, target & 0xFFFF, target >> 16
        ad = unit.select(source)
        if not ad & VALID:
            raise adr.Fault(PATH_INVALID, source)
        unit.entry(10, ad)
        words = [unit.part(10, "DP", 0, 4, False)]
        if not words[0] & 4:                           # OD Valid
            raise adr.Fault(PATH_INVALID, source)
        words += [unit.part(10, "DP", 4, 4, False), unit.part(10, "DP", 8, 8, False)]
        into = unit.select(selector)
        unit.resolve(9, into)
        if not into & WRITE:
            raise adr.Fault(0x4000 | adr.ENVIRONMENT | adr.NO_WRITE, selector, at)
        if at + 20 > unit.s[9].data_length:
            raise adr.Fault(0x4000 | adr.ENVIRONMENT | adr.OVERFLOW, selector, at)
        for offset, size, value in ((0, 4, ad), (4, 4, words[0]), (8, 4, words[1]), (12, 8, words[2])):
            unit.part(9, "DP", at + offset, size, True, value)

    # ------------------------------------------------------------ environments
    def enter(self, env, selector):
        """ENV Entry [p.10-83]."""
        unit, level = self.unit, MAX_LEVEL
        ad = unit.select(selector)
        if ad & VALID:
            unit.copied(ad)
            unit.resolve(9, ad)
            level = unit.s[9].base_level
        unit.part(4, "DP", ENTERED - 2 + 2 * env, 2, True, level)
        unit.part(0, "AP", 4 + env, 4, True, ad & ~DELETE)
        if ad & VALID:
            unit.move(env, 9)
        else:
            unit.s[env] = None
            self.events.add("environment left")

    def op_enter_env_1(self, selector):
        self.enter(1, selector)

    def op_enter_env_2(self, selector):
        self.enter(2, selector)

    def op_enter_env_3(self, selector):
        self.enter(3, selector)

    def op_set_ctxt_mode(self, value):
        self.unit.part(0, "DP", 0, 2, True, value)
        self.status = value

    def op_adj_sp(self, change):
        """The new stack pointer obeys the limits of push and pop (B52)."""
        before = self.sp
        after = before + change - (change >> 15 << 16)
        if after < 0:
            raise adr.Fault(UNDERFLOW)
        if after > min(self.unit.s[0].data_length, 0xFFFF):
            raise adr.Fault(STACK_OVERFLOW)
        self.spill()
        self.sp, self.lowest = after, min(self.lowest, after)
        return before

    # --------------------------------------------------------- CALL and RETURN
    def op_call(self, link, word):
        self.call(link, word)

    def op_call_thru_domain(self, link, word):
        self.call(link, word, through=True)

    def call(self, selector, word, through=False):
        """Context Call [pp.10-83, 10-84]. Every check comes before the first store (B46)."""
        unit = self.unit
        link = 0 if selector == 4 else unit.select(selector)
        if through:
            unit.resolve(8, unit.part(0, "AP", 3, 4, False), kind=DOMAIN)
            domain = self.domain_entry(8, word >> 2 & 0x3FFF)
        else:
            domain = unit.select(word & 0xFFFF)
        unit.copied(domain)
        unit.resolve(8, domain, kind=DOMAIN)
        code = self.domain_entry(8, word >> 18)        # inside the refinement (B47)
        unit.resolve(9, code, kind=INSTRUCTIONS)
        if not code & CALL:
            raise adr.Fault(CALL_RIGHTS)
        lengths, start = unit.part(9, "DP", 0, 4, False), unit.part(9, "DP", 4, 4, False)
        if unit.s[9].data_length <= 8:                 # bit 64 must be inside
            raise adr.Fault(DISPLACEMENT)
        sizes = unit.part(4, "DP", SIZES, 4, False)
        data, access = lengths & 0xFFFF, lengths >> 16
        if data < 15 or access < 63 or data > sizes & 0xFFFF or access > sizes >> 16:
            raise adr.Fault(SIZE_FAULT)
        domain, offset = self.base_of(domain)
        if offset:
            self.events.add("call through a refinement")
        dai = (word >> 16 & 0xFFFC) + offset & 0xFFFF
        domain = (domain | WRITE) & ~DELETE
        unit.resolve(8, domain, kind=DOMAIN)
        constants = self.domain_entry(8, start >> 18)
        new = unit.part(0, "AP", 9, 4, False)
        unit.resolve(11, new, kind=CONTEXT)
        descriptors, storage = (unit.part(0, "AP", k, 4, False) for k in (10, 11))
        level = unit.part(4, "DP", LEVEL, 2, False)

        self.spill()
        unit.entry(10, new)
        unit.part(10, "DP", 4, 4, True, lengths)
        unit.flush(True, False)                        # an operand may have used the old lengths
        unit.resolve(11, new)
        for k in range(14, (access + 1) // 4):
            unit.part(11, "AP", k, 4, True, 0)
        at = 0
        while at <= data:                              # 8 bytes, or single ones at the end
            size = 8 if at + 7 <= data else 1
            unit.part(11, "DP", at, size, True, 0)
            at += size
        for k, ad in ((3, domain), (4, constants), (5, domain), (6, 0), (7, 0), (10, descriptors), (11, storage),
                      (12, link), (13, 0)):
            unit.part(11, "AP", k, 4, True, ad)
        for k, value in ((0, self.status), (2, start & 0xFFFF), (4, dai), (6, 64)):
            unit.part(11, "DP", k, 2, True, value)
        for k, value in ((0, self.status), (2, self.sp), (4, self.dai), (6, self.following)):
            unit.part(0, "DP", k, 2, True, value)
        unit.part(4, "DP", LEVEL, 2, True, level + 1)
        unit.part(4, "AP", 3, 4, True, new)
        for k, value in ((0, unit.s[8].base_level), (2, MAX_LEVEL), (4, MAX_LEVEL)):
            unit.part(4, "DP", ENTERED + k, 2, True, value)
        self.moved_to(code)
        unit.move(1, 8)
        unit.s[2] = unit.s[3] = None
        self.switch(self.status, start & 0xFFFF, dai, 64)
        self.events.add("call")

    def switch(self, status, sp, dai, ip):
        """The context in S11 with the instruction object in S9 becomes the current one."""
        self.unit.move(0, 11)
        self.unit.move(6, 9)
        self.status, self.sp, self.tos = status, sp, None
        self.before = ip, sp, None
        self.following, self.target = ip, (dai, ip)
        self.dai = dai
        self.lowest = self.bottom = sp
        self.commit()

    def lock(self, s):
        """Object Locking [p.10-63] by the processor: lock status 01, processor ID [p.9-9]."""
        unit = self.unit
        word = unit.part(5, "DP", 2, 2, False) & 0xFF00 | 1
        for _ in range(RETRIES + 1):
            old = unit.part(s, "DP", 0, 2, False, half=1)
            free = not old & 3
            unit.part(s, "DP", 0, 2, True, word if free else old, half=2)
            if free:
                return
            self.events.add("lock taken")
        raise adr.Fault(PSO_LOCK)

    def op_ret(self, code=2):
        unit, status = self.unit, self.process_status
        if status >> 6 & 1 and status >> 4 & 3 == FLOW and not self.hushed:                 # [p.12-36], B51
            self.events.add(f"trace event {code}")
            return self.trace(self.dai, self.ip, code)
        caller = unit.part(0, "AP", 8, 4, False)
        if not caller & RETURN:
            raise adr.Fault(CONTEXT_RIGHTS)
        unit.resolve(11, caller, kind=CONTEXT)
        first, second = unit.part(11, "DP", 0, 4, False), unit.part(11, "DP", 4, 4, False)
        dai, ip = second & 0xFFFF, second >> 16
        unit.resolve(8, unit.part(11, "AP", 3, 4, False), kind=DOMAIN)
        code_ad = self.domain_entry(8, dai >> 2)
        unit.resolve(9, code_ad, kind=INSTRUCTIONS)
        if ip >> 3 >= unit.s[9].data_length:
            raise adr.Fault(DISPLACEMENT)
        levels = []
        for env in (1, 2, 3):                          # B50
            ad = unit.part(11, "AP", 4 + env, 4, False)
            unit.s[11 + env] = None
            if ad & VALID:
                unit.resolve(11 + env, ad)
            levels.append(unit.s[11 + env].base_level if ad & VALID else MAX_LEVEL)
        mine, theirs = unit.part(0, "AP", 11, 4, False), unit.part(11, "AP", 11, 4, False)
        block = None
        if mine != theirs:                             # local storage to give back
            unit.entry(10, theirs)
            low = unit.part(10, "DP", 0, 4, False)
            if low & 7 != 7:
                raise adr.Fault(adr.ENTRY | 23, 0, 0)
            access = unit.part(10, "DP", 6, 2, False)
            # Its segment: 8 bytes of prefix, the access part in units of 8 bytes, the fence [p.9-3]
            end = (low >> 8) - (access + 8 & ~7 if access > 2 else 0) - 8
            unit.resolve(15, unit.part(4, "AP", 0, 4, False), kind=PSO)
            block = 16 * (unit.part(15, "DP", 4, 2, False) & 0xFFF)
        mine, theirs = unit.part(0, "AP", 10, 4, False), unit.part(11, "AP", 10, 4, False)
        header = None
        if mine != theirs:                             # object descriptors to give back
            unit.entry(10, unit.part(4, "AP", 1, 4, False))
            header = unit.part(10, "DP", 0, 4, False)
            if header & 31 != 4:                       # a header entry (B17)
                raise adr.Fault(adr.ENTRY | 4, 0, 0)
        level = unit.part(4, "DP", LEVEL, 2, False)

        if block is not None:
            self.events.add("storage given back")
            self.lock(15)
            dirty = unit.part(15, "DP", block + 8, 2, False)
            unit.part(15, "DP", block + 4, 4, True, end)
            unit.part(15, "DP", block + 8, 2, True, dirty | 2)
            unit.part(15, "DP", 0, 2, True, 0)
        if header is not None:
            self.events.add("descriptors given back")
            unit.part(10, "DP", 0, 4, True, header & 0xFFFFF | (theirs >> 4 & 0xFFF) << 20)
        unit.part(4, "DP", LEVEL, 2, True, level - 1)
        unit.part(4, "AP", 3, 4, True, caller)
        for k, value in enumerate(levels):
            unit.part(4, "DP", ENTERED + 2 * k, 2, True, value)
        self.moved_to(code_ad)
        unit.flush(True, False)
        for env in (1, 2, 3):
            unit.move(env, 11 + env)
        self.switch(first & 0xFFFF, first >> 16, dai, ip)
        self.bottom = 16
        self.events.add("return")
        return None

    def op_ret_fault(self):
        self.op_ret(3)
        if "return" in self.events:
            raise adr.Fault(RETURN_FAULT)
