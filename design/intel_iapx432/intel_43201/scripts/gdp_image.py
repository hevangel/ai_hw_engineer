"""Build a Release 3.2 memory image from the field tables of the 43202 specification.

The layout is the smallest one in which data operators can run: directory, object
tables, one processor, one context, one instruction object and one data object.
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
PROCESSOR, CARRIER, PROCESS = 0x400, 0x640, 0x780
CONTEXT, CODE, DATA = 0x900, 0x2000, 0x3000
SEG_CONTEXT, SEG_CODE, SEG_DATA, SEG_CARRIER, SEG_PROCESS = 1, 2, 3, 4, 5
DATA_SLOT = 14                                        # of the context's access part
DATA_SELECTOR = DATA_SLOT << 2                        # environment 0


class Image:
    def __init__(self, processor_id=1, size=0x4000, stack_bytes=0x400):
        self.ram = bytearray(size)
        for i, v in enumerate([HEADER, descriptor(PROCESSORS, 64, 0, 1), descriptor(DIRECTORY, 64, 0, 1),
                               descriptor(OBJECTS, 96, 0, 1)]):
            self.put(DIRECTORY + 16 * i, v, 16)
        self.put(PROCESSORS, HEADER, 16)
        self.put(PROCESSORS + 16 * processor_id, descriptor(PROCESSOR, 64, 80, 6, 1), 16)
        self.put(OBJECTS, HEADER, 16)
        self.put(OBJECTS + 16 * SEG_CONTEXT, descriptor(CONTEXT, 16 + stack_bytes, 128, 4, 1), 16)
        self.put(OBJECTS + 16 * SEG_CODE, descriptor(CODE, 512, 0, 3, 1), 16)
        self.put(OBJECTS + 16 * SEG_DATA, descriptor(DATA, 0x1000, 0, 0), 16)
        self.put(OBJECTS + 16 * SEG_CARRIER, descriptor(CARRIER, 32, 64, 8, 1), 16)
        self.put(OBJECTS + 16 * SEG_PROCESS, descriptor(PROCESS, 96, 64, 5, 1), 16)
        self.slot(PROCESSOR, 0, ad(3, SEG_CARRIER))   # current process carrier
        self.slot(CARRIER, 7, ad(3, SEG_PROCESS))     # carried object
        self.slot(PROCESS, 3, ad(3, SEG_CONTEXT))
        self.put(CODE + 4, 16, 2)                     # initial operand stack pointer
        self.context, self.code = ad(3, SEG_CONTEXT), ad(3, SEG_CODE)
        self.slot(CONTEXT, 0, self.context)
        self.slot(CONTEXT, DATA_SLOT, ad(3, SEG_DATA))
        self.put(CONTEXT + 2, 16, 2)                  # operand stack pointer
        self.put(CONTEXT + 6, 64, 2)                  # instruction pointer

    def inexact_fault(self, on):
        self.put(PROCESS + 20, pack("process_status", inexact_control=on), 2)

    def put(self, address, value, size):
        self.ram[address:address + size] = value.to_bytes(size, "little")

    def get(self, address, size):
        return int.from_bytes(self.ram[address:address + size], "little")

    def slot(self, fence, index, value):
        self.put(fence - 4 * (index + 1), value, 4)
