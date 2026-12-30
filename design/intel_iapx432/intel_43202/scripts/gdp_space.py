"""Random object spaces for tests: tables, objects, refinements and faulty descriptors."""
import gdp_address as adr

FULL = 0xE | 0xF << 16                                 # all rights
TABLES = range(4, 9)                                   # directory indices in use; 9 to 14 stay empty
ENTRIES = 24


def pack(structure, **values):
    word = 0
    for name, v in values.items():
        msb, lsb = adr.FIELDS[structure][name]
        assert 0 <= v < 1 << msb - lsb + 1, (name, v)
        word |= v << lsb
    return word


def ad(directory, segment, rights=FULL):
    return pack("access_descriptor", access_valid=1, segment_index=segment, directory_index=directory) | rights


def rights(rng):
    return rng.choice([FULL] * 12 + [FULL & ~(1 << 18), FULL & ~(1 << 19), rng.getrandbits(4) << 16])


class Space:
    """Writes tables and descriptors into a memory that holds a directory at `directory`."""
    def __init__(self, rng, memory, directory, tables, objects, end, faulty=True, registers=0x1000, huge=True):
        """tables, objects: first free address for each. registers: size of the interconnect space.
        huge: also lengths that reach beyond the memory in use."""
        self.rng, self.memory, self.faulty, self.registers = rng, memory, faulty, registers
        self.next, self.end, self.huge = objects, end, huge
        self.kind, self.word = {}, {}
        for n, d in enumerate(TABLES):
            base = tables + n * 16 * ENTRIES
            word = pack("storage_descriptor", entry_type=3, od_valid=1, dp_valid=1, allocated=1, base_address=base,
                        dp_length=16 * ENTRIES - 1 - (rng.choice([0, 0, 1, 15]) if huge else 0), system_type=1, altered=rng.getrandbits(1),
                        accessed=rng.getrandbits(1), processor_type=rng.getrandbits(1))
            memory.put(directory + 16 * d, word, 16)
            for k in range(ENTRIES):
                self.entry(d, k, base + 16 * k)
        self.valid = [k for k, v in self.kind.items() if v[0] in ("storage", "refinement")]

    def entry(self, d, k, at):
        rng = self.rng
        done = [x for x, v in self.kind.items() if v[0] == "storage"]
        choice = rng.randrange(20)
        kind, info = "storage", None
        if choice < 5 and done:
            word, info, good = self.refinement(rng.choice(done))
            kind = "refinement" if good else "bad refinement"
        elif choice == 5:
            kind, word = "interconnect", pack("interconnect_descriptor", entry_type=0, od_valid=1, entry_subtype=1,
                                              base_address=2 * rng.randrange(self.registers // 2 - 32),
                                              length=2 * rng.randint(1, 32) - 1, level=rng.randrange(8))
        else:
            word, info = self.storage()
        if self.faulty and rng.randrange(4) == 0:
            word ^= rng.choice([1 << rng.randrange(8), 1 << 4, 1 << 3, 1 << 2, rng.randrange(1, 32), 2 << 69, 6 << 69,
                                1 << 8 if kind == "interconnect" else 4] + [1 << 63, 1 << 47] * self.huge
                               + [1 << 8] * (3 if kind == "interconnect" else 0))
            kind = "bad " + kind
        if self.huge and kind in ("storage", "interconnect") and rng.randrange(3 if kind == "interconnect" else 16) == 0:
            # An object at either end of the address space, partly beyond it
            word = word & ~(0xFFFFFF << 8) | rng.choice([8 * rng.randrange(4), (1 << 24) - 8 * rng.randrange(1, 9)]) << 8
            kind = "bad " + kind
        self.kind[d, k], self.word[d, k] = (kind, info), word
        self.memory.put(at, word, 16)

    def storage(self):
        rng = self.rng
        dp, ap = rng.choice([0, 1, 7, rng.randint(2, 40), 2 * rng.randint(16, 128)]), 4 * rng.choice([0, 0, 3, 24])
        base = self.next + ap + 7 & ~7
        if base + dp + 8 > self.end:
            base, dp, ap = self.end - 64, 32, 0
        self.next = base + dp + 1
        return pack("storage_descriptor", entry_type=3, od_valid=1, dp_valid=int(dp > 0), allocated=1,
                    base_address=base, dp_length=max(dp, 1) - 1, ap_length=max(ap, 1) - 1,
                    altered=rng.getrandbits(1), accessed=rng.getrandbits(1), system_type=rng.randrange(15),
                    processor_type=rng.getrandbits(1), level=rng.randrange(8)), (dp, ap)

    def refinement(self, of):
        rng, (dp, ap) = self.rng, self.kind[of][1]
        od, oa = rng.randint(0, dp // 2), 4 * rng.randint(0, ap // 8)
        ld, la = rng.randint(0, dp - od), 4 * rng.randint(0, (ap - oa) // 4)
        if self.faulty and rng.randrange(12) == 0:
            od += dp - od - ld + 1                     # one byte beyond the base object
        return pack("refinement_descriptor", entry_type=2, od_valid=1, dp_valid=int(ld > 0),
                    bypass_segment_index=of[1], bypass_directory_index=of[0], dp_length=max(ld, 1) - 1, dp_offset=od,
                    ap_offset=oa, ap_length=max(la, 1) - 1, system_type=rng.randrange(15),
                    processor_type=rng.getrandbits(1), level=rng.randrange(8)), (ld, la), not ld or od + ld <= dp

    def data(self, key):
        """Address of the data part of a good object."""
        word = self.word[key]
        if self.kind[key][0] == "storage":
            return word >> 8 & 0xFFFFFF
        r = adr.unpack("refinement_descriptor", word)
        base = self.word[r["bypass_directory_index"], r["bypass_segment_index"]]
        return (base >> 8 & 0xFFFFFF) + r["dp_offset"]

    def any_ad(self):
        """Mostly an access descriptor for a good object, else a faulty one."""
        rng = self.rng
        k = rng.randrange(40 if self.faulty else 20)
        if k < 20:
            return ad(*rng.choice(self.valid), rights(rng))
        if k == 20:
            return rng.getrandbits(31) << 1
        if k == 21:
            return ad(rng.randrange(9, 40), rng.randrange(ENTRIES))
        if k == 22:
            return ad(rng.choice(TABLES), rng.randrange(ENTRIES, 64))
        return ad(rng.choice(TABLES), rng.randrange(ENTRIES), rights(rng))
