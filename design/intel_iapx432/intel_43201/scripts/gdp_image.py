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
CONTEXT, DATA, CODE, PROCESS, OTHER = (OBJECT[n][1] for n in ("CONTEXT", "DATA", "CODE", "PROCESS", "OTHER"))
DATA_SLOT, OTHER_SLOT = 14, 15                        # of the context's access part, environment 0
DATA_SELECTOR, OTHER_SELECTOR = DATA_SLOT << 2, OTHER_SLOT << 2
PROCESS_ID = 0x5A5 << 2                               # bits 1:0 must be 00 [p.9-42]
FAULT_AREA = PROCESS + 48                             # context fault data area
TABLE = 3                                             # directory index of the object table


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

    @staticmethod
    def ad(name, rights=RIGHTS):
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
