"""Oracle paging, privilege-transition and exception tests; no guest media.

Run from design/intel_pentium/p5 with:
    python3 -m unittest discover -s tb -p 'test_oracle_paging.py' -v

Architectural basis: Intel Pentium Processor Family Developer's Manual,
vol. 3, order 241430-004: ch. 11 (paging, 4 KiB and 4 MiB pages, Accessed
and Dirty bits), ch. 14 sections 14.6-14.7 (gates, stack switch through the
TSS, error codes), ch. 25 INT and IRET pseudo-code.

The UnicornBehaviour tests pin what Unicorn 2.1.4 itself does, because the
oracle depends on it (which faults reach UC_HOOK_INTR, the EIP it reports,
where the error code is, Accessed/Dirty updates, IRET to an outer ring).
Every machine is built in memory with distinct linear and physical
addresses where translation matters; assertions use exact PCs and bytes.
"""
import json
import tempfile
import unittest
from pathlib import Path

from unicorn import (Uc, UcError, UC_ARCH_X86, UC_MODE_32, UC_HOOK_INTR,
                     UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE)
from unicorn import x86_const as x

import oracle
from oracle import (DualEngine, LinearAddressFault, ProtectedInterruptFault,
                    context_error_code, generate, page_walk,
                    protected_interrupt_entry)


def segment(base, access, limit=0xfffff, flags=0xc):
    """Eight-byte GDT descriptor, encoded independently of the oracle."""
    raw = bytearray(8)
    raw[0:2] = (limit & 0xffff).to_bytes(2, "little")
    raw[2:5] = base.to_bytes(4, "little")[:3]
    raw[5] = access
    raw[6] = ((limit >> 16) & 0x0f) | (flags << 4)
    raw[7] = (base >> 24) & 0xff
    return bytes(raw)


def gate(offset, selector=0x08, access=0x8e):
    return (offset & 0xffff).to_bytes(2, "little") + selector.to_bytes(2, "little") + \
        bytes((0, access)) + (offset >> 16).to_bytes(2, "little")


def _entry_without_end(*args, **kwargs):
    """protected_interrupt_entry with the old_exception reset disabled."""
    saved = oracle.end_exception_delivery
    oracle.end_exception_delivery = lambda uc: None
    try:
        return protected_interrupt_entry(*args, **kwargs)
    finally:
        oracle.end_exception_delivery = saved


def dword(value):
    return (value & 0xffffffff).to_bytes(4, "little")


def dwords(uc, address, count):
    raw = uc.mem_read(address, 4 * count)
    return [int.from_bytes(raw[i:i + 4], "little") for i in range(0, 4 * count, 4)]


GDT = 0x1000
TSS = 0x1800
IDT = 0x2000
PD = 0x10000
PT = 0x11000
RING0_CODE = 0x3000
RING3_CODE = 0x4000
HANDLER = 0x5000
RING3_ESP = 0x7000
RING0_ESP = 0x8000      # TSS ESP0
SETUP_ESP = 0x9000


class Machine:
    """Flat 32-bit protected mode in one UC_MODE_32 engine.

    GDT: 08h ring-0 code, 10h ring-0 data, 18h ring-3 code, 20h ring-3
    data, 28h a 32-bit TSS whose SS0:ESP0 is 0010h:00008000h. All code and
    data descriptors already have the Accessed bit set, so interrupt entry
    makes no descriptor writes. `remap` gives page -> physical page for a
    non-identity mapping when paging is on.
    """

    def __init__(self, paging=False, remap=None, user_pages=True, absent=(), deliver=True):
        self.uc = uc = Uc(UC_ARCH_X86, UC_MODE_32)
        uc.mem_map(0, 0x800000)
        gdt = (bytes(8) + segment(0, 0x9b) + segment(0, 0x93) + segment(0, 0xfb) +
               segment(0, 0xf3) + segment(TSS, 0x89, limit=0x67, flags=0))
        self.remap = dict(remap or {})
        self.physical = lambda linear: (self.remap.get(linear >> 12, linear >> 12) << 12) | (linear & 0xfff)
        self.write(GDT, gdt)
        tss = bytearray(0x68)
        tss[4:8] = dword(RING0_ESP)
        tss[8:10] = (0x10).to_bytes(2, "little")
        self.write(TSS, bytes(tss))
        uc.reg_write(x.UC_X86_REG_GDTR, (0, GDT, len(gdt) - 1, 0))
        uc.reg_write(x.UC_X86_REG_IDTR, (0, IDT, 0x7ff, 0))
        uc.reg_write(x.UC_X86_REG_CR0, 0x11)
        uc.reg_write(x.UC_X86_REG_CS, 0x08)
        for register in (x.UC_X86_REG_SS, x.UC_X86_REG_DS, x.UC_X86_REG_ES):
            uc.reg_write(register, 0x10)
        uc.reg_write(x.UC_X86_REG_ESP, SETUP_ESP)
        if paging:
            uc.mem_write(PD, dword(PT | 7))
            for page in range(1024):
                if page in absent:
                    entry = (page << 12) | 6
                else:
                    entry = (self.remap.get(page, page) << 12) | (7 if user_pages else 3)
                uc.mem_write(PT + 4 * page, dword(entry))
            uc.reg_write(x.UC_X86_REG_CR3, PD)
            uc.reg_write(x.UC_X86_REG_CR0, 0x80000011)
        self.transactions = []
        self.vectors = []
        self.kind = "int"
        if deliver:
            uc.hook_add(UC_HOOK_INTR, self._interrupt)
            # The oracle always has memory hooks; Unicorn behaves differently
            # with them (see TaskSwitchTraceTests).
            uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, lambda *args: None)

    def write(self, linear, data):
        """Write by linear address, one byte at a time through the mapping."""
        for offset, byte in enumerate(data):
            self.uc.mem_write(self.physical(linear + offset), bytes((byte,)))

    def _interrupt(self, uc, vector, user):
        self.vectors.append(vector)
        protected_interrupt_entry(uc, vector, self.transactions, 0, kind=self.kind)

    def step(self, count=1):
        uc = self.uc
        cs_base = 0  # every code segment here has base 0
        uc.emu_start(cs_base + uc.reg_read(x.UC_X86_REG_EIP), 0, count=count)

    def enter_ring3(self, code):
        """LTR 28h, then a ring-0 IRET to 1Bh:RING3_CODE on 23h:RING3_ESP."""
        self.write(RING3_CODE, code)
        frame = b"".join(dword(v) for v in (RING3_CODE, 0x1b, 0x202, RING3_ESP, 0x23))
        self.write(SETUP_ESP - 20, frame)
        self.uc.reg_write(x.UC_X86_REG_ESP, SETUP_ESP - 20)
        # mov ax,28h; ltr ax; iretd
        self.write(RING0_CODE, bytes.fromhex("66 b8 28 00 0f 00 d8 cf"))
        self.uc.reg_write(x.UC_X86_REG_EIP, RING0_CODE)
        self.step(3)
        assert self.uc.reg_read(x.UC_X86_REG_CS) == 0x1b
        assert self.uc.reg_read(x.UC_X86_REG_EIP) == RING3_CODE


class PageWalkTests(unittest.TestCase):
    def setUp(self):
        self.memory = {}

    def read(self, address):
        return self.memory.get(address)

    def test_4k_page(self):
        self.memory[0x10000 + 4 * 1] = 0x00011003           # PDE for 00400000h
        self.memory[0x11000 + 4 * 2] = 0x00abc003           # PTE for 00402000h
        self.assertEqual(page_walk(self.read, 0x10000, 0, 0x00402123), 0x00abc123)

    def test_4m_page_needs_cr4_pse(self):
        self.memory[0x10000 + 4 * 2] = 0x01c00083           # PS=1, frame 01C00000h
        self.memory[0x01c00000 + 4 * 0x123] = 0x00555003    # read if PS is ignored
        self.assertEqual(page_walk(self.read, 0x10000, 0x10, 0x00923456), 0x01d23456)
        # CR4.PSE=0: PS is ignored and the PDE frame is a page table.
        self.assertEqual(page_walk(self.read, 0x10000, 0, 0x00923456), 0x00555456)

    def test_not_present_pde_and_pte(self):
        self.memory[0x10000] = 0x00011002
        self.assertIsNone(page_walk(self.read, 0x10000, 0, 0x00001000))
        self.memory[0x10000] = 0x00011001
        self.memory[0x11004] = 0x00022006
        self.assertIsNone(page_walk(self.read, 0x10000, 0, 0x00001000))
        self.assertIsNone(page_walk(self.read, 0x10000, 0, 0x00002000))  # PTE absent from memory


class DualEngineTests(unittest.TestCase):
    def paged_engine(self):
        cpu = DualEngine(0x200000)
        cpu.mem_write(PD, dword(PT | 3) + dword(0x12000 | 3))
        for page in range(1024):
            cpu.mem_write(PT + 4 * page, dword((page << 12) | 3))
        # 00400000h -> 50000h, 00401000h -> 20000h, 00402000h not present.
        cpu.mem_write(0x12000, dword(0x50003) + dword(0x20003) + dword(0x60002))
        cpu.mem_write(GDT, bytes(8) + segment(0, 0x9b) + segment(0, 0x93))
        cpu.reg_write(x.UC_X86_REG_GDTR, (0, GDT, 0x17, 0))
        cpu.reg_write(x.UC_X86_REG_CR3, PD)
        cpu.reg_write(x.UC_X86_REG_CR0, 0x80000011)
        cpu.refresh_paging()
        return cpu

    def test_linear_read_splits_at_page_boundary(self):
        cpu = self.paged_engine()
        cpu.mem_write(0x50ffc, bytes.fromhex("01 02 03 04"))
        cpu.mem_write(0x20000, bytes.fromhex("05 06 07 08"))
        self.assertTrue(cpu.paging)
        self.assertEqual(cpu.translate(0x00400ffe), 0x50ffe)
        self.assertEqual(bytes(cpu.linear_read(0x00400ffc, 8)), bytes(range(1, 9)))
        with self.assertRaises(LinearAddressFault):
            cpu.linear_read(0x00401ffe, 4)

    def test_engine_switch_flushes_stale_translation(self):
        cpu = self.paged_engine()
        cpu.select(True)
        cpu.reg_write(x.UC_X86_REG_CS, 0x08)
        cpu.reg_write(x.UC_X86_REG_DS, 0x10)
        cpu.mem_write(RING0_CODE, bytes.fromhex("a1 00 00 40 00 90"))  # mov eax,[00400000h]
        cpu.mem_write(0x50000, dword(0x11111111))
        cpu.mem_write(0x70000, dword(0x22222222))
        cpu.emu_start(RING0_CODE, 0, count=1)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_EAX), 0x11111111)
        # The guest remaps the page and reloads CR3 while the 16-bit engine
        # is active; only that engine's TLB sees the reload.
        cpu.select(False)
        cpu.mem_write(0x12000, dword(0x70003))
        cpu.reg_write(x.UC_X86_REG_CR3, PD)
        cpu.select(True)
        cpu.reg_write(x.UC_X86_REG_EIP, RING0_CODE)
        cpu.emu_start(RING0_CODE, 0, count=1)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_EAX), 0x22222222)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_EIP), RING0_CODE + 5)

    def test_engine_switch_without_flush_would_be_stale(self):
        """Control for the test above: Unicorn really keeps per-engine TLBs."""
        cpu = self.paged_engine()
        cpu.select(True)
        cpu.reg_write(x.UC_X86_REG_CS, 0x08)
        cpu.reg_write(x.UC_X86_REG_DS, 0x10)
        cpu.mem_write(RING0_CODE, bytes.fromhex("a1 00 00 40 00 90"))
        cpu.mem_write(0x50000, dword(0x11111111))
        cpu.mem_write(0x70000, dword(0x22222222))
        cpu.emu_start(RING0_CODE, 0, count=1)
        cpu.select(False)
        cpu.mem_write(0x12000, dword(0x70003))
        cpu.reg_write(x.UC_X86_REG_CR3, PD)
        cpu.paging = False      # suppress the TLB flush in select()
        cpu.select(True)
        cpu.reg_write(x.UC_X86_REG_EIP, RING0_CODE)
        cpu.emu_start(RING0_CODE, 0, count=1)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_EAX), 0x11111111)


class UnicornBehaviourTests(unittest.TestCase):
    """Measured Unicorn 2.1.4 behaviour the oracle relies on."""

    def second_page_fault_vector(self, finish_delivery):
        """Vector of a #PF raised by the handler of an earlier #PF."""
        machine = Machine(paging=True, absent=(0x600, 0x601), deliver=False)
        uc = machine.uc
        vectors = []

        def hook(uc, vector, user):
            vectors.append(vector)
            if len(vectors) == 1:
                entry = protected_interrupt_entry if finish_delivery else _entry_without_end
                entry(uc, vector, [], 0, kind="exception")
            uc.emu_stop()
        uc.hook_add(UC_HOOK_INTR, hook)
        machine.write(IDT + 14 * 8, gate(HANDLER))
        # Handler: add esp,4; mov dword [00601000h],1 (another absent page).
        machine.write(HANDLER, bytes.fromhex("83 c4 04 c7 05 00 10 60 00 01 00 00 00"))
        machine.write(RING0_CODE, bytes.fromhex("c7 05 00 00 60 00 01 00 00 00"))
        uc.emu_start(RING0_CODE, 0, count=1)
        self.assertEqual(uc.reg_read(x.UC_X86_REG_EIP), HANDLER)
        uc.emu_start(HANDLER, 0, count=1)
        uc.emu_start(HANDLER + 3, 0, count=1)
        return vectors

    def test_hook_delivery_leaves_exception_in_flight(self):
        # Without end_exception_delivery, the handler's own #PF becomes #DF.
        self.assertEqual(self.second_page_fault_vector(False), [14, 8])
        self.assertEqual(self.second_page_fault_vector(True), [14, 14])

    def run_fault(self, code, cr0_extra=0, paging=False, absent=()):
        machine = Machine(paging=paging, absent=absent, deliver=False)
        seen = []

        def hook(uc, vector, user):
            seen.append((vector, uc.reg_read(x.UC_X86_REG_EIP),
                         context_error_code(bytes(uc.context_save())),
                         uc.reg_read(x.UC_X86_REG_CR2)))
            uc.emu_stop()
        uc = machine.uc
        uc.hook_add(UC_HOOK_INTR, hook)
        if cr0_extra:
            uc.reg_write(x.UC_X86_REG_CR0, uc.reg_read(x.UC_X86_REG_CR0) | cr0_extra)
        machine.write(RING0_CODE, bytes.fromhex(code))
        try:
            uc.emu_start(RING0_CODE, 0, count=4)
        except UcError as exc:
            return exc
        return seen

    def test_exceptions_reach_the_hook_with_faulting_eip(self):
        # #DE from DIV ECX=0 at 3002h, after XOR ECX,ECX.
        self.assertEqual(self.run_fault("31 c9 f7 f1")[0], (0, 0x3002, 0, 0))
        # #NM from FLD1 with CR0.TS, with CR0.EM, and WAIT with TS+MP.
        self.assertEqual(self.run_fault("d9 e8", cr0_extra=8)[0][:2], (7, 0x3000))
        self.assertEqual(self.run_fault("d9 e8", cr0_extra=4)[0][:2], (7, 0x3000))
        self.assertEqual(self.run_fault("9b", cr0_extra=0x0a)[0][:2], (7, 0x3000))
        # #GP(1234h) from MOV DS: error code at blob offset 5424.
        self.assertEqual(self.run_fault("66 b8 34 12 8e d8")[0], (13, 0x3004, 0x1234, 0))

    def test_page_fault_sets_cr2_before_the_hook(self):
        # Supervisor write to the not-present page 00600000h: error code 2.
        seen = self.run_fault("c7 05 10 00 60 00 01 00 00 00", paging=True, absent=(0x600,))
        self.assertEqual(seen[0], (14, 0x3000, 2, 0x00600010))

    def test_invalid_opcode_is_an_engine_error_not_a_hook(self):
        result = self.run_fault("0f 0b")
        self.assertIsInstance(result, UcError)

    def test_page_walk_sets_accessed_and_dirty_without_hooks(self):
        machine = Machine(paging=True, user_pages=False)
        uc = machine.uc
        accesses = []
        uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE,
                    lambda uc, kind, address, size, value, user: accesses.append((address, size)))
        # mov eax,[4000h]; mov dword [5000h],1
        machine.write(RING0_CODE, bytes.fromhex("a1 00 40 00 00 c7 05 00 50 00 00 01 00 00 00"))
        uc.emu_start(RING0_CODE, 0, count=2)
        self.assertEqual(accesses, [(0x4000, 4), (0x5000, 4)])
        self.assertEqual(dwords(uc, PD, 1), [PT | 0x27])          # A set
        self.assertEqual(dwords(uc, PT + 4 * 3, 3),
                         [0x3023, 0x4023, 0x5063])                # code A, read A, write A+D

    def test_4m_page_write_sets_pde_accessed_and_dirty(self):
        machine = Machine()
        uc = machine.uc
        uc.mem_write(PD, dword(0x83))
        uc.reg_write(x.UC_X86_REG_CR4, 0x10)
        uc.reg_write(x.UC_X86_REG_CR3, PD)
        uc.reg_write(x.UC_X86_REG_CR0, 0x80000011)
        machine.write(RING0_CODE, bytes.fromhex("c7 05 00 50 00 00 01 00 00 00"))
        uc.emu_start(RING0_CODE, 0, count=1)
        self.assertEqual(dwords(uc, PD, 1), [0xe3])

    def test_iret_to_outer_ring_pops_ss_esp_and_nulls_inner_data_segments(self):
        machine = Machine()
        uc = machine.uc
        uc.reg_write(x.UC_X86_REG_FS, 0x23)
        uc.reg_write(x.UC_X86_REG_GS, 0x10)
        machine.enter_ring3(bytes.fromhex("90"))
        self.assertEqual(uc.reg_read(x.UC_X86_REG_SS), 0x23)
        self.assertEqual(uc.reg_read(x.UC_X86_REG_ESP), RING3_ESP)
        self.assertEqual([uc.reg_read(r) for r in (x.UC_X86_REG_DS, x.UC_X86_REG_ES,
                                                     x.UC_X86_REG_FS, x.UC_X86_REG_GS)],
                         [0, 0, 0x23, 0])


class PrivilegeTransitionTests(unittest.TestCase):
    def test_ring3_int_gate_uses_tss_stack_and_iret_returns(self):
        machine = Machine()
        uc = machine.uc
        machine.write(IDT + 0x30 * 8, gate(HANDLER, access=0xee))
        machine.write(HANDLER, bytes.fromhex("cf"))
        machine.enter_ring3(bytes.fromhex("cd 30 90"))
        machine.transactions.clear()
        machine.step()                           # INT 30h
        self.assertEqual(machine.vectors, [0x30])
        self.assertEqual((uc.reg_read(x.UC_X86_REG_CS), uc.reg_read(x.UC_X86_REG_EIP)),
                         (0x08, HANDLER))
        self.assertEqual((uc.reg_read(x.UC_X86_REG_SS), uc.reg_read(x.UC_X86_REG_ESP)),
                         (0x10, RING0_ESP - 20))
        self.assertEqual(uc.reg_read(x.UC_X86_REG_EFLAGS) & 0x200, 0)
        frame = [RING3_CODE + 2, 0x1b, 0x202, RING3_ESP, 0x23]
        self.assertEqual(dwords(uc, RING0_ESP - 20, 5), frame)
        target = segment(0, 0x9b)
        stack = segment(0, 0x93)
        high = int.from_bytes(gate(HANDLER, access=0xee)[4:], "little")
        low = int.from_bytes(gate(HANDLER, access=0xee)[:4], "little")
        self.assertEqual(machine.transactions, [
            (0, 0, IDT + 0x180, 4, low), (0, 0, IDT + 0x184, 4, high),
            (0, 0, GDT + 8, 4, int.from_bytes(target[:4], "little")),
            (0, 0, GDT + 12, 4, int.from_bytes(target[4:], "little")),
            (0, 0, TSS + 4, 4, RING0_ESP), (0, 0, TSS + 8, 2, 0x10),
            (0, 0, GDT + 0x10, 4, int.from_bytes(stack[:4], "little")),
            (0, 0, GDT + 0x14, 4, int.from_bytes(stack[4:], "little")),
            (0, 1, RING0_ESP - 4, 4, 0x23), (0, 1, RING0_ESP - 8, 4, RING3_ESP),
            (0, 1, RING0_ESP - 12, 4, 0x202), (0, 1, RING0_ESP - 16, 4, 0x1b),
            (0, 1, RING0_ESP - 20, 4, RING3_CODE + 2),
        ])
        machine.step()                           # Unicorn's own IRETD
        self.assertEqual((uc.reg_read(x.UC_X86_REG_CS), uc.reg_read(x.UC_X86_REG_EIP)),
                         (0x1b, RING3_CODE + 2))
        self.assertEqual((uc.reg_read(x.UC_X86_REG_SS), uc.reg_read(x.UC_X86_REG_ESP)),
                         (0x23, RING3_ESP))

    def test_ring3_int_rejected_by_dpl0_gate(self):
        machine = Machine()
        machine.write(IDT + 0x30 * 8, gate(HANDLER, access=0x8e))
        machine.enter_ring3(bytes.fromhex("cd 30"))
        machine.transactions.clear()
        with self.assertRaises(ProtectedInterruptFault):
            machine.step()
        self.assertFalse(any(item[1] for item in machine.transactions))
        self.assertEqual(machine.uc.reg_read(x.UC_X86_REG_CS), 0x1b)

    def test_ring3_page_fault_pushes_error_code_with_paged_tables(self):
        # The IDT page and the ring-0 stack page sit at other physical pages,
        # so every logged transfer must carry a translated address.
        remap = {IDT >> 12: 0x20, (RING0_ESP - 1) >> 12: 0x30}
        machine = Machine(paging=True, remap=remap, absent=(0x600,))
        uc = machine.uc
        machine.kind = "exception"
        machine.write(IDT + 14 * 8, gate(HANDLER, access=0x8e))
        machine.enter_ring3(bytes.fromhex("c7 05 00 00 60 00 01 00 00 00"))
        machine.transactions.clear()
        machine.step()
        self.assertEqual(machine.vectors, [14])
        self.assertEqual(uc.reg_read(x.UC_X86_REG_CR2), 0x00600000)
        self.assertEqual((uc.reg_read(x.UC_X86_REG_CS), uc.reg_read(x.UC_X86_REG_EIP)),
                         (0x08, HANDLER))
        self.assertEqual((uc.reg_read(x.UC_X86_REG_SS), uc.reg_read(x.UC_X86_REG_ESP)),
                         (0x10, RING0_ESP - 24))
        # User write to a not-present page: error code 6 (U/S=1, W/R=1, P=0).
        frame = [6, RING3_CODE, 0x1b, 0x202, RING3_ESP, 0x23]
        self.assertEqual(dwords(uc, 0x30000 + 0x1000 - 24, 6), frame)
        self.assertEqual(machine.transactions[0][2], 0x20000 + 14 * 8)
        writes = [item[2:] for item in machine.transactions if item[1]]
        self.assertEqual(writes, [(0x30ffc, 4, 0x23), (0x30ff8, 4, RING3_ESP),
                                  (0x30ff4, 4, 0x202), (0x30ff0, 4, 0x1b),
                                  (0x30fec, 4, RING3_CODE), (0x30fe8, 4, 6)])

    def test_same_ring_gp_pushes_selector_error_code(self):
        machine = Machine()
        uc = machine.uc
        machine.kind = "exception"
        machine.write(IDT + 13 * 8, gate(HANDLER, access=0x8f))  # trap gate
        machine.write(RING0_CODE, bytes.fromhex("66 b8 34 12 8e d8"))
        uc.reg_write(x.UC_X86_REG_EFLAGS, 0x202)
        uc.reg_write(x.UC_X86_REG_EIP, RING0_CODE)
        machine.step()                           # mov ax,1234h
        machine.step()                           # mov ds,ax faults
        self.assertEqual(machine.vectors, [13])
        self.assertEqual((uc.reg_read(x.UC_X86_REG_CS), uc.reg_read(x.UC_X86_REG_EIP)),
                         (0x08, HANDLER))
        self.assertEqual(uc.reg_read(x.UC_X86_REG_ESP), SETUP_ESP - 16)
        self.assertEqual(dwords(uc, SETUP_ESP - 16, 4), [0x1234, RING0_CODE + 4, 0x08, 0x202])
        self.assertEqual(uc.reg_read(x.UC_X86_REG_EFLAGS) & 0x200, 0x200)  # trap gate keeps IF


class PagedTraceTests(unittest.TestCase):
    """generate() on a ROM that enables paging with a non-identity mapping.

    Linear 00400000h (code) -> 80000h, 00401000h -> 83000h, 00402000h ->
    85000h, 00403000h (IDT) -> 20000h. The trace rows carry linear PCs;
    memory transfers carry the physical address of their first byte.
    """

    def build_rom(self):
        rom = bytearray(0x10000)
        rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
        gdt_offset, gdtr_offset, idtr_offset, pm_offset, paged_offset = 0x40, 0x60, 0x68, 0x200, 0x400
        rom[gdt_offset:gdt_offset + 24] = bytes(8) + segment(0, 0x9b) + segment(0, 0x93)
        rom[gdtr_offset:gdtr_offset + 6] = (23).to_bytes(2, "little") + dword(0xf0000 + gdt_offset)
        rom[idtr_offset:idtr_offset + 6] = (0x7ff).to_bytes(2, "little") + dword(0x00403000)
        real = bytes.fromhex("fa 2e 66 0f 01 16") + gdtr_offset.to_bytes(2, "little") + \
            bytes.fromhex("0f 20 c0 0c 01 0f 22 c0 66 ea") + dword(0xf0000 + pm_offset) + b"\x08\x00"
        rom[0x100:0x100 + len(real)] = real
        paged = bytes.fromhex(
            "0f ba e0 03"                            # 400000 bt eax,3
            "c7 05 fe 1f 40 00 44 33 22 11"          # 400004 mov dword [401ffeh],11223344h
            "8b 1d fe 1f 40 00"                      # 40000e mov ebx,[401ffeh]
            "cd 40"                                  # 400014 int 40h
            "8b 0d fe 3f 40 00"                      # 400016 mov ecx,[403ffeh], #PF once
            "90")                                    # 40001c stop here
        rom[paged_offset:paged_offset + len(paged)] = paged
        rom[paged_offset + 0x100] = 0xcf             # 400100 iretd
        # 400110: map 404000h -> 87000h, drop the error code, retry.
        page_fault = bytes.fromhex("c7 05 10 20 01 00 03 70 08 00 83 c4 04 cf")
        rom[paged_offset + 0x110:paged_offset + 0x110 + len(page_fault)] = page_fault
        pm = bytearray(bytes.fromhex(
            "66 b8 10 00 8e d8 8e c0 8e d0 bc 00 90 00 00"
            "bf 00 10 01 00 b8 03 00 00 00 b9 10 01 00 00"   # identity 0..110FFFh
            "ab 05 00 10 00 00 e2 f8"
            "c7 05 00 00 01 00 03 10 01 00"                # PDE0 -> 11000h
            "c7 05 04 00 01 00 03 20 01 00"                # PDE1 -> 12000h
            "c7 05 00 20 01 00 03 00 08 00"                # 400000 -> 80000h
            "c7 05 04 20 01 00 03 30 08 00"                # 401000 -> 83000h
            "c7 05 08 20 01 00 03 50 08 00"                # 402000 -> 85000h
            "c7 05 0c 20 01 00 03 00 02 00"                # 403000 -> 20000h
            "c7 05 00 02 02 00 00 01 08 00"                # IDT[40h] low
            "c7 05 04 02 02 00 00 8e 40 00"                # IDT[40h] high
            "c7 05 70 00 02 00 10 01 08 00"                # IDT[0Eh] low
            "c7 05 74 00 02 00 00 8e 40 00"                # IDT[0Eh] high
            "66 c7 05 fe 0f 02 00 aa bb"                   # tail of the 403000h page
            "66 c7 05 00 70 08 00 cc dd"                   # head of the 404000h page
            "be") + dword(0xf0000 + paged_offset) + bytes.fromhex(
            "bf 00 00 08 00 b9 00 02 00 00 fc f3 a4"        # copy 200h code bytes
            "0f 01 1d") + dword(0xf0000 + idtr_offset) + bytes.fromhex(
            "b8 00 00 01 00 0f 22 d8 0f 20 c0 0d 00 00 00 80 0f 22 c0"
            "b8 00 00 40 00 ff e0"))
        rom[pm_offset:pm_offset + len(pm)] = pm
        return bytes(rom)

    def run_paged(self, tmp, **kwargs):
        return generate(self.build_rom(), "paged", 0, 0x0040001c,
                        instruction_budget=5000, output_dir=Path(tmp), **kwargs)

    def test_paged_rows_use_linear_pc_and_physical_transfers(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.run_paged(tmp)
            lines = (Path(tmp) / "paged.trace").read_text().splitlines()
            rows = [[int(v, 16) for v in line.split()] for line in lines[1:]]
            mem = [[int(v, 16) for v in line.split()] for line in
                   (Path(tmp) / "paged.mem").read_text().splitlines()]
            exceptions = (Path(tmp) / "paged.exc").read_text().split()
        self.assertEqual(lines[0].split()[1:], ["40001c", "90"])
        at = {}
        for index, row in enumerate(rows):
            at.setdefault(row[0], []).append(index)

        def accesses(index):
            return [m[1:] for m in mem if m[0] == index]

        (bt,) = at[0x00400000]
        self.assertEqual(rows[bt][2], 0x00400004)    # next linear PC
        self.assertEqual(rows[bt][15], 0xf76b)       # Capstone mask for BT in 32-bit code
        # A dword across the 401000h/402000h boundary (83000h and 85000h):
        # one transfer at the physical address of its first byte.
        (store,) = at[0x00400004]
        self.assertEqual(accesses(store), [[1, 0x83ffe, 4, 0x11223344]])
        (load,) = at[0x0040000e]
        self.assertEqual(accesses(load), [[0, 0x83ffe, 4, 0x11223344]])
        self.assertEqual((rows[load][5] >> 48) & 0xffff, 0x3344)   # BX
        self.assertEqual((rows[load][14] >> 48) & 0xffff, 0x1122)             # EBX high
        # INT 40h reads the gate from the IDT page at 20000h.
        (software,) = at[0x00400014]
        self.assertEqual(rows[software][2], 0x00400100)
        self.assertEqual(accesses(software)[:2], [[0, 0x20200, 4, 0x00080100],
                                                  [0, 0x20204, 4, 0x00408e00]])
        writes = [m[1:] for m in accesses(software) if m[0]]
        self.assertEqual([w[0] for w in writes], [0x8ffc, 0x8ff8, 0x8ff4])
        self.assertEqual(writes[1:], [[0x8ff8, 4, 8], [0x8ff4, 4, 0x00400016]])
        # The crossing read into the absent 404000h page faults first: no
        # read is logged, the #PF frame holds error code 0 and the faulting
        # EIP, and the handler maps the page; the retry reads both pages.
        fault, retry = at[0x00400016]
        self.assertEqual(rows[fault][2], 0x00400110)
        fault_accesses = accesses(fault)
        self.assertEqual(fault_accesses[:2], [[0, 0x20070, 4, 0x00080110],
                                              [0, 0x20074, 4, 0x00408e00]])
        fault_writes = [m[1:] for m in fault_accesses if m[0]]
        self.assertEqual([w[0] for w in fault_writes], [0x8ffc, 0x8ff8, 0x8ff4, 0x8ff0])
        self.assertEqual([w[2] for w in fault_writes[1:]], [8, 0x00400016, 0])
        self.assertFalse([m for m in fault_accesses if m[0] == 0 and m[1] == 0x20ffe])
        self.assertEqual(exceptions, [f"{fault:x}", "e", "0", "404000"])
        self.assertEqual(accesses(retry), [[0, 0x20ffe, 4, 0xddccbbaa]])
        self.assertEqual(rows[retry][2], 0x0040001c)
        self.assertEqual(retry, len(rows) - 1)

    def test_window_instruction_bytes_come_from_the_linear_pc(self):
        with tempfile.TemporaryDirectory() as tmp:
            summary = self.run_paged(tmp, explore=True, trace_window=(0, 5000))
            window = [json.loads(line) for line in
                      (Path(tmp) / "paged.window.jsonl").read_text().splitlines()]
        self.assertEqual(summary["stop_reason"], "checkpoint_reached")
        rows = {row["physical_pc"]: row for row in window}
        self.assertEqual(rows["0x00400000"]["instruction_bytes"], "0fbae003")
        self.assertEqual(rows["0x00400004"]["instruction_bytes"], "c705fe1f400044332211")


class TaskSwitchTraceTests(unittest.TestCase):
    """JMP to an available 32-bit TSS inside generate().

    With memory hooks installed, Unicorn 2.1.4 performs the switch but
    leaves EIP at the JMP; the oracle restores the EIP the incoming TSS
    supplied (Intel 241430-004 ch. 13, task switching).
    """

    def test_jmp_to_tss_resumes_at_the_incoming_eip(self):
        rom = bytearray(0x10000)
        rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
        tss_a, tss_b, target = 0x5000, 0x5100, 0xf0300
        gdt = (bytes(8) + segment(0, 0x9b) + segment(0, 0x93) +
               segment(tss_a, 0x89, limit=0x67, flags=0) + segment(tss_b, 0x89, limit=0x67, flags=0))
        rom[0x40:0x40 + len(gdt)] = gdt
        rom[0x80:0x86] = (len(gdt) - 1).to_bytes(2, "little") + dword(0xf0040)
        real = bytes.fromhex("fa 2e 66 0f 01 16 80 00 0f 20 c0 0c 01 0f 22 c0 66 ea") + \
            dword(0xf0200) + b"\x08\x00"
        rom[0x100:0x100 + len(real)] = real
        pm = bytearray(bytes.fromhex("66 b8 10 00 8e d8 8e c0 8e d0 bc 00 90 00 00"))
        for field, value in ((0x20, target), (0x24, 0x2), (0x28, 0x1234), (0x38, 0x7000),
                             (0x48, 0x10), (0x4c, 0x08), (0x50, 0x10), (0x54, 0x10)):
            pm += bytes.fromhex("c7 05") + dword(tss_b + field) + dword(value)
        pm += bytes.fromhex("66 b8 18 00 0f 00 d8")          # ltr 18h
        jump = 0xf0200 + len(pm)
        pm += bytes.fromhex("ea 00 00 00 00 20 00 f4")       # jmp 0020h:0
        rom[0x200:0x200 + len(pm)] = pm
        rom[0x300:0x302] = bytes.fromhex("90 90")
        with tempfile.TemporaryDirectory() as tmp:
            generate(bytes(rom), "task", 0, target + 1, instruction_budget=500,
                     output_dir=Path(tmp))
            rows = [[int(v, 16) for v in line.split()] for line in
                    (Path(tmp) / "task.trace").read_text().splitlines()[1:]]
            mem = [[int(v, 16) for v in line.split()] for line in
                   (Path(tmp) / "task.mem").read_text().splitlines()]
        (index,) = [i for i, row in enumerate(rows) if row[0] == jump]
        self.assertEqual(rows[index][2], target)
        self.assertEqual(rows[index + 1][0], target)
        self.assertEqual(rows[index + 1][5] & 0xffff, 0x1234)      # EAX from TSS B
        self.assertEqual(rows[index][4], target)                   # EIP after the switch
        # The outgoing TSS A image saves the EIP after the 7-byte JMP.
        saved = [m for m in mem if m[0] == index and m[1] == 1 and m[2] == tss_a + 0x20]
        self.assertEqual(saved, [[index, 1, tss_a + 0x20, 4, jump + 7]])


if __name__ == "__main__":
    unittest.main()
