"""Build a Release 3.2 memory image from the field tables of the 43202 specification.

Image is the smallest set of objects that a processor needs to start from INIT and a
START message: directory, object tables, processor, communication object, carriers,
port, process, context, domain and instruction objects. Two further objects serve as
operands: DATA (data part) and OTHER (both parts).
"""
import os

SPEC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "intel_43202", "spec")
RIGHTS = 0x000F0000 | 0xE                             # delete, unchecked copy, read, write, type


def formats():
    out = {}
    with open(os.path.join(SPEC, "gdp_r32_formats.tsv")) as f:
        for line in f:
            c = line.rstrip("\n").split("\t")
            if not line.startswith("#") and c[0] != "structure":
                out[(c[0], c[2])] = (int(c[3]), int(c[4]))
    return out


FIELDS = formats()


def pack(structure, **values):
    word = 0
    for name, v in values.items():
        msb, lsb = FIELDS[(structure, name)]
        assert 0 <= v < 1 << (msb - lsb + 1), (name, v)
        word |= v << lsb
    return word


def descriptor(fence, dp, ap, system_type, processor_type=0, level=0):
    return pack("storage_descriptor", entry_type=3, od_valid=1, dp_valid=int(dp > 0), allocated=1,
                base_address=fence, dp_length=max(dp, 1) - 1, ap_length=max(ap, 1) - 1,
                system_type=system_type, processor_type=processor_type, level=level)


def ad(directory, segment, rights=RIGHTS):
    return pack("access_descriptor", access_valid=1, segment_index=segment, directory_index=directory) | rights


HEADER = pack("header_entry", entry_type=0, entry_header=1)
DIRECTORY, PROCESSORS, OBJECTS = 8, 0x100, 0x500      # ledger B24 for the first
STACK = 16                                            # initial operand stack pointer
CODE_DAI = 2 << 2                                     # domain AD 2; the index is in bits 15:2
# name: segment index, fence, data bytes, access bytes, system type
OBJECT = {
    "CONTEXT": (1, 0x900, 0x410, 128, 4), "CODE": (2, 0x2000, 512, 0, 3), "DATA": (3, 0x3000, 0x1000, 0, 0),
    "CARRIER": (4, 0x640, 72, 64, 8), "PROCESS": (5, 0x780, 96, 64, 5), "DOMAIN": (6, 0x1040, 0, 64, 2),
    "FAULT_CODE": (7, 0x1080, 64, 0, 3), "PCO": (8, 0x1100, 10, 0, 16), "PORT": (9, 0x1200, 32, 16, 7),
    "NORMAL_CARRIER": (10, 0x1300, 12, 64, 8), "OTHER": (11, 0x1880, 64, 64, 0),
}
PROCESSOR = 0x400
CAPACITY = 4                                          # message queue entries of a port
MEMORY = 0x13000                                      # end of an image with processes
# Two processes that are ready to run, in the table of system objects, behind all other memory
# name: segment index, fence, data bytes, access bytes, system type
READY_OBJECT = {**{f"P{k}": (57 + k, 0x12040 + 0x100 * k, 96, 64, 5) for k in range(2)},
                **{f"C{k}": (59 + k, 0x12240 + 0x100 * k, 72, 64, 8) for k in range(2)},
                **{f"X{k}": (61 + k, 0x12480 + 0x200 * k, 0x100, 128, 4) for k in range(2)},
                "DPORT": (63, 0x12900, 32, 16, 7)}                   # the dispatching port
OTHER_DAI = 3 << 2                                    # domain AD 3: the other instruction object
CONTEXT, DATA, CODE, PROCESS, OTHER = (OBJECT[n][1] for n in ("CONTEXT", "DATA", "CODE", "PROCESS", "OTHER"))
DATA_SLOT, OTHER_SLOT = 14, 15                        # of the context's access part, environment 0
DATA_SELECTOR, OTHER_SELECTOR = DATA_SLOT << 2, OTHER_SLOT << 2
PROCESS_ID = 0x5A5 << 2                               # bits 1:0 must be 00 [p.9-42]
FAULT_AREA = PROCESS + 48                             # context fault data area
TABLE = 3                                             # directory index of the object table

# Objects for the operators on objects, contexts and domains, in a table of their own. Its first
# entry is the header that the process names as its object table header [p.9-14].
SYSTEM_TABLE, SYSTEM = 14, 0x4800                     # directory index and address
SYSTEM_ENTRIES, STACK_END = 64, 45                    # entries 34 to 45 are free for the stack SRO
HEAP_TABLE, HEAP_AT, HEAP_ENTRIES = 13, 0x6D00, 16     # the object table of the heap SROs
STACK_BLOCK = 0x6400, 0x6B00                           # free storage of the process
HEAP_BLOCKS = (0x7000, 0x7100, 0), (0x7100, 0x7C00, 2), (0x7C00, 0x8000, 1)     # the second one is dirty
CONTEXTS = 5                                          # that can be called, one after another
CONTEXT_ROOM = 0x180, 128                             # largest data and access part of these
# name: segment index, fence, data bytes, access bytes, system type
SYSTEM_OBJECT = {
    **{f"CONTEXT{k}": (k, 0x4E80 + 0x200 * k, 0x100, 128, 4) for k in range(1, CONTEXTS + 1)},
    "DOMAIN2": (6, 0x5AC0, 0, 64, 2), "DOMAIN3": (7, 0x5B80, 0, 128, 2),
    "TCO1": (9, 0x5BA0, 8, 8, 14), "TCO2": (10, 0x5BC0, 8, 8, 14), "TCO3": (11, 0x5BE0, 8, 8, 14),
    "TDO1": (12, 0x5C00, 8, 0, 13), "TDO2": (13, 0x5C10, 8, 0, 13), "TYPED1": (14, 0x5C60, 32, 32, 12),
    "TYPED2": (16, 0x5CC0, 32, 32, 12), "TDO": (17, 0x5CE0, 8, 0, 13), "GLOBALS": (18, 0x5D40, 32, 32, 0),
    "LOCAL1": (32, 0x6C40, 32, 16, 0), "LOCAL2": (33, 0x5DD0, 32, 16, 0), "PSO": (21, 0x5E00, 48, 0, 10),
    "SRO": (26, 0x5E80, 4, 12, 9), "HEAP": (27, 0x5EA0, 80, 0, 10), "SCO": (28, 0x5F00, 4, 0, 11),
    "SRO0": (29, 0x5F40, 4, 12, 9),
    # Ports, the carriers that wait at them and the communication object of another processor
    "PORT": (46, 0x6E20, 48, 24, 7), "PORT2": (47, 0x6E70, 48, 24, 7), "W0": (48, 0x6EC8, 12, 36, 8),
    "W1": (49, 0x6F00, 12, 36, 8), "W2": (50, 0x6F38, 12, 36, 8), "W3": (51, 0x6F70, 12, 36, 8),
    "PCO2": (52, 0x6F80, 10, 0, 16), "SC1": (53, 0x6FB8, 12, 36, 8), "SC2": (54, 0x6FE8, 12, 36, 8),
    "PORT3": (56, 0x6C80, 48, 24, 7),
    "SRO1": (30, 0x5F80, 4, 12, 9),                 # its claim is no storage claim object
    "SUB1": (22, 0x6000, 512, 0, 3), "SUB2": (23, 0x6200, 512, 0, 3),
}
# name: segment index, base object, offset and length of the access part and of the data part, system type
REFINEMENT = {"DOMAIN3R": (8, "DOMAIN3", 16, 64, 0, 0, 2), "TYPED1R": (15, "TYPED1", 4, 16, 8, 16, 12),
              "SC2R": (55, "SC2", 0, 36, 0, 12, 8)}

# Interconnect objects, in the same table: name: segment index, interconnect address, bytes
INTERCONNECT = {"ICT": (24, 0x100, 32), "ICT_ODD": (25, 0x201, 16)}


class Image:
    def __init__(self, processor_id=1, size=0x4000, domain=True):
        """Without a domain a fault has no handler, so the emulator stops and reports it."""
        self.ram = bytearray(size)
        for i, v in enumerate([HEADER, descriptor(PROCESSORS, 64, 0, 1), descriptor(DIRECTORY, 64, 0, 1),
                               descriptor(OBJECTS, 256, 0, 1)]):
            self.put(DIRECTORY + 16 * i, v, 16)
        self.put(PROCESSORS, HEADER, 16)
        self.put(PROCESSORS + 16 * processor_id, descriptor(PROCESSOR, 64, 80, 6, 1), 16)
        self.put(OBJECTS, HEADER, 16)
        for index, fence, dp, ap, kind in OBJECT.values():
            self.put(OBJECTS + 16 * index, descriptor(fence, dp, ap, kind, int(kind != 0)), 16)
        self.context, self.code = self.ad("CONTEXT"), self.ad("CODE")

        self.put(PROCESSOR + 2, pack("processor_status", processor_id=processor_id), 2)
        for index, name in ((0, "CARRIER"), (1, "PCO"), (4, "NORMAL_CARRIER"), (5, "PORT"), (12, "NORMAL_CARRIER"),
                            (13, "PORT")):
            self.slot(PROCESSOR, index, self.ad(name))
        for offset, v in ((2, 1), (4, 1), (6, 1), (8, processor_id)):    # START, one response, one processor
            self.put(OBJECT["PCO"][1] + offset, v, 2)
        self.put(OBJECT["PORT"][1] + 4, 16, 2)        # head of the free list
        self.slot(OBJECT["CARRIER"][1], 7, self.ad("PROCESS"))
        self.put(OBJECT["CARRIER"][1] + 2, 1, 2)      # process carrier
        self.slot(PROCESS, 3, self.context)
        for offset in (16, 18):                       # no limit of periods, the longest period
            self.put(PROCESS + offset, 0xFFFF, 2)
        self.slot(PROCESS, 5, self.ad("CARRIER"))
        self.put(PROCESS + 32, PROCESS_ID, 2)

        self.slot(CONTEXT, 0, self.context)
        if domain:
            self.slot(CONTEXT, 3, self.ad("DOMAIN"))
        self.slot(CONTEXT, DATA_SLOT, self.ad("DATA"))
        self.slot(CONTEXT, OTHER_SLOT, self.ad("OTHER"))
        self.put(CONTEXT + 2, STACK, 2)
        self.put(CONTEXT + 4, CODE_DAI, 2)
        self.put(CONTEXT + 6, 64, 2)                  # instruction pointer
        for index, name in ((0, "FAULT_CODE"), (1, "FAULT_CODE"), (2, "CODE")):
            self.slot(OBJECT["DOMAIN"][1], index, self.ad(name))
        for name in ("CODE", "FAULT_CODE"):
            self.put(OBJECT[name][1] + 4, STACK, 2)

    def add_system(self):
        """The objects of SYSTEM_OBJECT and REFINEMENT, linked with the processor, process and context.
        A CALL gives the next context these lengths and this level itself or finds them: B48."""
        self.put(DIRECTORY + 16 * SYSTEM_TABLE, descriptor(SYSTEM, SYSTEM_ENTRIES * 16, 0, 1), 16)
        self.ram[SYSTEM:0x8000] = bytes(0x8000 - SYSTEM)
        self.put(SYSTEM, HEADER | pack("header_entry", stack_ot_header=1, free_index=SYSTEM_OBJECT["LOCAL2"][0],
                                    end_index=STACK_END), 16)
        for name, (index, fence, dp, ap, kind) in SYSTEM_OBJECT.items():
            level = index + 1 if kind == 4 else 0
            self.put(SYSTEM + 16 * index, descriptor(fence, dp, ap, kind, int(kind not in (0, 12)), level), 16)
        for index, base, ap_offset, ap, dp_offset, dp, kind in REFINEMENT.values():
            self.put(SYSTEM + 16 * index, pack(
                "refinement_descriptor", entry_type=2, od_valid=1, dp_valid=int(dp > 0), bypass_segment_index=
                SYSTEM_OBJECT[base][0], bypass_directory_index=SYSTEM_TABLE, dp_length=max(dp, 1) - 1, dp_offset=dp_offset,
                ap_offset=ap_offset, ap_length=ap - 1, system_type=kind, processor_type=int(kind != 12)), 16)
        for index, address, length in INTERCONNECT.values():
            self.put(SYSTEM + 16 * index, pack("interconnect_descriptor", od_valid=1, entry_subtype=1,
                                              base_address=address, length=length - 1), 16)
        for name, tdo in (("TYPED1", "TDO1"), ("TYPED2", "TDO2")):
            self.put(SYSTEM + 16 * SYSTEM_OBJECT[name][0] + 12, self.ad(tdo), 4)
        # Type control: rights 31:0, a type test and one of the type definition [p.9-35]
        for name, word, tdo in (("TCO1", 0x000F000E | 12 << 8 | 0x11, "TDO1"), ("TCO2", 0x000C0002, "TDO1"),
                                ("TCO3", 0x00040004 | 0 << 8 | 0x10, "TDO2")):
            fence = SYSTEM_OBJECT[name][1]
            self.put(fence, word, 4)
            self.slot(fence, 0, self.ad(tdo))
        chain = [self.context] + [self.ad(f"CONTEXT{k}") for k in range(1, CONTEXTS + 1)] + [0]
        for k in range(CONTEXTS + 1):
            fence = CONTEXT if k == 0 else SYSTEM_OBJECT[f"CONTEXT{k}"][1]
            self.slot(fence, 0, chain[k])
            self.slot(fence, 8, chain[k - 1] if k else 0)
            self.slot(fence, 9, chain[k + 1])
        at = OBJECTS + 16 * OBJECT["CONTEXT"][0] + 10
        self.put(at, 1, 2)                            # level of the first context
        for index in (10, 11):
            self.slot(CONTEXT, index, self.ad("LOCAL1"))
        for index, name in ((0, "PSO"), (4, "GLOBALS")):
            self.slot(PROCESS, index, self.ad(name))
        self.slot(PROCESS, 1, ad(SYSTEM_TABLE, 0))
        for offset, value in ((2, 1), (4, CONTEXT_ROOM[0] - 1), (6, CONTEXT_ROOM[1] - 1)):
            self.put(PROCESS + offset, value, 2)
        self.slot(PROCESSOR, 10, self.ad("TDO"))
        pso = SYSTEM_OBJECT["PSO"][1]                 # one storage block, number 1
        for offset, value, size in ((2, 1, 2), (4, 1, 2), (16, STACK_BLOCK[0], 4), (20, STACK_BLOCK[1], 4), (24, 1, 4)):
            self.put(pso + offset, value, size)
        self.add_heap()

    def add_ports(self, rng):
        """Two ports with random queues. W0 and W1 are process carriers that wait at PORT and are
        forwarded to PORT2; W2 and W3 are processor carriers that wait there."""
        for k, name in enumerate(("W0", "W1", "W2", "W3")):
            at = SYSTEM_OBJECT[name][1]
            processor = k >= 2
            self.put(at + 2, 0 if processor else 1, 2)
            self.slot(at, 8, self.ad("PCO2"))
            if not processor:                          # what Forward Carrier takes
                self.slot(at, 2, rng.choice([0, self.ad("PORT2"), self.ad("PORT2")]))
                self.slot(at, 4, self.ad(rng.choice(["DATA", "OTHER", "GLOBALS", "TDO1"])))
                self.put(at + 8, rng.randrange(4) << 16 | rng.choice([0, 0, 1, 3, 200, 0xFFFF]), 4)
        for name, waiting, senders in (("PORT", ["W0", "W1"], True), ("PORT2", ["W2", "W3"], False)):
            self.fill_port(rng, SYSTEM_OBJECT[name][1], self.ad(name), [(SYSTEM_OBJECT[w][1], self.ad(w)) for w in waiting],
                           senders, lambda: self.ad(rng.choice(["DATA", "OTHER", "GLOBALS", "TDO1", "TYPED2"])))
        other = SYSTEM_OBJECT["PCO2"][1]
        self.put(other, rng.choice([0, 0, 0, 0x0201]), 2)          # perhaps locked
        self.put(other + 4, rng.choice([0, 0, 1]), 2)              # perhaps busy
        for offset, value in ((6, rng.choice([1, 1, 3])), (8, 2)):    # responses to wait for; processor 2
            self.put(other + offset, value, 2)

    def add_processes(self, rng):
        """The current process with its lock, and at the dispatching port, the object PORT, up to two
        processes that are ready to run. They start in the instruction object OTHER of the domain."""
        self.ram += bytes(max(MEMORY - len(self.ram), 0))
        lock = 0x0101                                  # by processor 1
        self.put(PROCESS, lock, 2)
        carrier = OBJECT["CARRIER"][1]
        self.put(carrier, lock, 2)
        port = ad(SYSTEM_TABLE, READY_OBJECT["DPORT"][0])
        for index in (5, 13):                          # the processor dispatches from it
            self.slot(PROCESSOR, index, port)
        self.slot(PROCESS, 6, port)
        self.slot(carrier, 2, port)
        self.slot(carrier, 4, self.ad("CARRIER") if rng.randrange(8) else self.ad("OTHER"))
        self.put(carrier + 8, rng.randrange(4) << 16, 4)
        self.put(PROCESSOR + 2, pack("processor_status", processor_id=1, processor_state=4), 2)
        for name, (index, fence, dp, ap, kind) in READY_OBJECT.items():
            self.put(SYSTEM + 16 * index, descriptor(fence, dp, ap, kind, 1, 1 if kind == 4 else 0), 16)
        for k in range(2):
            process, waiting, context = (READY_OBJECT[f"{c}{k}"][1] for c in "PCX")
            mine = {c: ad(SYSTEM_TABLE, READY_OBJECT[f"{c}{k}"][0]) for c in "PCX"}
            waited = rng.randrange(4) == 0             # it was blocked in a RECEIVE
            self.put(process + 20, 1 | (128 if waited else 0) | (rng.randrange(8) == 0) << 13, 2)
            self.put(process + 32, PROCESS_ID + 4 * (k + 1), 2)
            for index, value in ((0, self.ad("PSO")), (3, mine["X"]), (5, mine["C"]), (6, port)):
                self.slot(process, index, value)
            self.put(waiting + 2, 1 | (4 if waited else 0), 2)
            self.slot(waiting, 7, mine["P"])
            self.slot(waiting, 4, mine["C"] if rng.randrange(8) else self.ad("OTHER"))
            if waited:
                self.slot(waiting, 6, self.ad(rng.choice(["DATA", "OTHER", "TDO1"])))
            if rng.randrange(8) == 0:
                self.slot(waiting, 3, self.ad("PORT2"))                # a saved second port
            if rng.randrange(8) == 0:                  # restart area: status, SP, DAI, IP
                for offset, value in ((16, 1), (18, STACK + 4), (20, OTHER_DAI), (22, 64)):
                    self.put(waiting + offset, value, 2)
            for index, value in ((0, mine["X"]), (3, self.ad("DOMAIN")), (4, self.ad("DATA")), (DATA_SLOT, self.ad("DATA")),
                                 (OTHER_SLOT, self.ad("OTHER"))):
                self.slot(context, index, value)
            for index in (16, 17):
                self.slot(context, index, self.ad("PORT" if index == 16 else "PORT2", RIGHTS & ~(3 << 18)))
            for offset, value in ((2, STACK), (4, OTHER_DAI), (6, 64)):
                self.put(context + offset, value, 2)
        count = rng.choice([0, 1, 1, 2, 2])
        self.fill_dispatching(count)
        # Scheduling: periods that may end soon, and the processes that do not wait perhaps delayed
        self.slot(PROCESS, 7, self.ad("PORT2"))
        for k, at in enumerate([PROCESS] + [READY_OBJECT[f"P{n}"][1] for n in range(2)]):
            self.put(at + 16, rng.choice([0xFFFF, 0xFFFF, 0, 2]), 2)
            self.put(at + 18, rng.choice([0xFFFF] * 6 + [1, 2, 4, 9]), 2)
            if k:
                self.slot(at, 7, self.ad("PORT2") if rng.randrange(4) else port)
        if rng.randrange(8):
            self.add_delayed(rng, [k for k in range(count, 2) if rng.randrange(3)])

    def add_delayed(self, rng, waiting):
        """The delay port of the processor, the object PORT3, with the ready processes of these numbers."""
        self.slot(PROCESSOR, 7, self.ad("PORT3"))
        self.slot(OBJECT["NORMAL_CARRIER"][1], 8, self.ad("PCO"))    # the processor wakes itself
        fence = SYSTEM_OBJECT["PORT3"][1]
        offsets = [16 + 8 * k for k in range(4)]
        queued, free = offsets[:len(waiting)], offsets[len(waiting):]
        for offset, value in ((0, 0), (2, 3), (4, free[0]), (6, queued[0] if queued else 0),
                              (8, queued[-1] if queued else 0), (10, 0)):
            self.put(fence + offset, value, 2)
        for chain in (queued, free):
            for k, at in enumerate(chain):
                self.put(fence + at, chain[k + 1] if k + 1 < len(chain) else 0, 2)
        for index in range(6):
            self.slot(fence, index, 0)
        for n, (k, at) in enumerate(zip(waiting, queued)):
            carrier = READY_OBJECT[f"C{k}"][1]
            mine = ad(SYSTEM_TABLE, READY_OBJECT[f"C{k}"][0])
            self.put(fence + at + 2, rng.choice([-1, 0, 1, 5, 10, 14, 20] if not n else [0, 1, 3]) & 0xFFFF, 4)
            self.slot(fence, at // 8, mine)
            self.slot(carrier, 3, ad(SYSTEM_TABLE, READY_OBJECT["DPORT"][0]))
            self.slot(carrier, 2, 0)
            self.slot(carrier, 4, mine)

    def fill_dispatching(self, count):
        """The dispatching port with this many of the ready processes."""
        fence = READY_OBJECT["DPORT"][1]
        offsets = [16, 24]
        for offset, value in ((0, 0), (2, 0), (4, offsets[count] if count < 2 else 0), (6, 16 if count else 0),
                              (8, offsets[count - 1] if count else 0)):
            self.put(fence + offset, value, 2)
        for k, offset in enumerate(offsets):
            self.put(fence + offset, offsets[k + 1] if k + 1 < 2 and k + 1 != count else 0, 2)
            self.slot(fence, 2 + k, ad(SYSTEM_TABLE, READY_OBJECT[f"C{k}"][0]) if k < count else 0)
        self.slot(fence, 0, 0)
        self.slot(fence, 1, 0)

    def add_surrogates(self, rng):
        """Two surrogate carriers that wait nowhere. SC2 also has a refinement."""
        for name in ("SC1", "SC2"):
            at = SYSTEM_OBJECT[name][1]
            self.put(at, rng.choice([0] * 9 + [0x0201]), 2)            # perhaps locked
            self.put(at + 2, rng.choice([2] * 9 + [1]), 2)             # perhaps no surrogate carrier
            self.put(at + 8, rng.randrange(4) << 16 | rng.choice([0, 0, 1, 3, 200, 0xFFFF]), 4)
            self.slot(at, 1, self.ad("PORT2") if rng.randrange(10) == 0 else 0)
            self.slot(at, 4, self.ad(rng.choice(["DATA", "OTHER", "GLOBALS", "TDO1", "SC1"])))
            self.slot(at, 8, self.ad("PCO2"))

    def fill_port(self, rng, fence, port, carriers, senders, message):
        """A port of any discipline. carriers: (fence, AD) of those that may wait there. senders: may
        they be blocked senders? message(): the AD of a message."""
        capacity = rng.randrange(1, CAPACITY + 1)
        count = rng.choice([0, rng.randrange(capacity + 1), capacity])
        offsets = rng.sample([16 + 8 * k for k in range(CAPACITY)], capacity)
        queued, free = offsets[:count], offsets[count:]
        discipline = rng.choice([0, 0, 1, 1, 2, 3])
        for offset, value in ((10, rng.choice([0, 0, 1, 0xFFF0])), (0, 0), (2, discipline), (4, free[0] if free else 0), (6, queued[0] if queued else 0),
                              (8, queued[-1] if queued else 0)):
            self.put(fence + offset, value, 2)
        for chain in (queued, free):
            for k, at in enumerate(chain):
                self.put(fence + at, chain[k + 1] if k + 1 < len(chain) else 0, 2)
        priorities = sorted((rng.randrange(4) if discipline < 3 else 0 for _ in queued), reverse=True)
        for k, (at, priority) in enumerate(zip(queued, priorities)):
            left = 0                                   # of a deadline relative to the entry before
            if discipline >= 2:                        # the first may have expired
                left = rng.choice([-3, 0, 1, 2, 5, 100] if not k else [0, 1, 2, 100]) & 0xFFFF
            self.put(fence + at + 2, priority << 16 | left, 4)
            self.slot(fence, at // 8, message())
        used = carriers[:rng.choice([0, 1, 1, len(carriers)])] if count == 0 or count == capacity and senders else []
        for k, (at, _) in enumerate(used):
            self.slot(at, 0, used[k + 1][1] if k + 1 < len(used) else 0)
            self.slot(at, 1, port)
            self.put(at, 0x101, 2)                     # locked while it waits
            if count:                                  # a blocked sender
                self.put(at + 2, 1 | 8, 2)
                self.slot(at, 5, message())
                self.put(at + 4, rng.randrange(4) << 16 | rng.choice([0, 0, 1, 3, 200, 0xFFFF]), 4)
        self.slot(fence, 0, used[0][1] if used else 0)
        self.slot(fence, 1, used[-1][1] if used else 0)

    def add_heap(self):
        """Two storage resource objects, one with a claim and level 1, one global without a claim.
        They share a table of free entries and a physical storage object with three blocks."""
        self.put(DIRECTORY + 16 * HEAP_TABLE, descriptor(HEAP_AT, HEAP_ENTRIES * 16, 0, 1), 16)
        self.put(HEAP_AT, HEADER | pack("header_entry", free_index=1), 16)
        for k in range(1, HEAP_ENTRIES):
            self.put(HEAP_AT + 16 * k, pack("free_entry", free_index=(k + 1) % HEAP_ENTRIES), 16)
        heap = SYSTEM_OBJECT["HEAP"][1]
        for offset, value in ((2, 1), (4, 2)):
            self.put(heap + offset, value, 2)
        for k, (begin, end, flags) in enumerate(HEAP_BLOCKS, 1):
            for offset, value, size in ((0, begin, 4), (4, end, 4), (8, flags, 4)):
                self.put(heap + 16 * k + offset, value, size)
        self.put(SYSTEM_OBJECT["SCO"][1], 0x1800, 4)
        for name, level, claim in (("SRO", 1, self.ad("SCO")), ("SRO0", 0, 0), ("SRO1", 1, self.ad("GLOBALS"))):
            fence = SYSTEM_OBJECT[name][1]
            self.put(fence + 2, level, 2)
            for index, value in ((0, self.ad("HEAP")), (1, ad(HEAP_TABLE, 0)), (2, claim)):
                self.slot(fence, index, value)

    def header(self, code, data=0x100, access=128, sp=STACK, constants=11 << 2):
        """What a CALL reads at the start of an instruction object [p.9-49]."""
        for offset, value in ((0, data - 1), (2, access - 1), (4, sp), (6, constants)):
            self.put(code + offset, value, 2)

    @staticmethod
    def ad(name, rights=RIGHTS):
        if name in REFINEMENT:
            return ad(SYSTEM_TABLE, REFINEMENT[name][0], rights)
        if name in INTERCONNECT:
            return ad(SYSTEM_TABLE, INTERCONNECT[name][0], rights)
        if name in SYSTEM_OBJECT:
            return ad(SYSTEM_TABLE, SYSTEM_OBJECT[name][0], rights)
        return ad(TABLE, OBJECT[name][0], rights)

    @staticmethod
    def entry(name):
        """Address of the object's descriptor."""
        return OBJECTS + 16 * OBJECT[name][0]

    def inexact_fault(self, on):
        self.put(PROCESS + 20, pack("process_status", inexact_control=on), 2)

    def put(self, address, value, size):
        self.ram[address:address + size] = value.to_bytes(size, "little")

    def get(self, address, size):
        return int.from_bytes(self.ram[address:address + size], "little")

    def slot(self, fence, index, value):
        self.put(fence - 4 * (index + 1), value, 4)
