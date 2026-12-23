"""Synthetic protected INT tests; no BIOS, DOS, or Doom image is needed.

Run from design/intel_pentium/p5 with:
    python3 -m unittest discover -s tb -p 'test_protected_interrupt.py' -v

The expected model transactions follow Intel Pentium manual 241430-004:
IDT[vector] is read as two dwords, then the target GDT descriptor is read as
two dwords to load the CS cache. A same-CPL 32-bit interrupt gate writes
EFLAGS, padded CS, and EIP as three dwords, in that push order. SS is already
cached at INT entry, so its descriptor is not an interrupt-time bus read.
The 16-bit handler's 66 CF reads those three dwords and returns to the saved
caller. The synthetic GDT deliberately gives CS and SS nonzero, distinct
bases; the SS descriptor is changed after MOV SS to verify the old hidden
base remains in use.
"""
import unittest

from unicorn import (Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INTR,
                     UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_READ,
                     UC_MEM_WRITE)
from unicorn import x86_const as x

from oracle import (ProtectedInterruptFault, UnsupportedPrivilegeTransition,
                    UnsupportedProtectedInterrupt, _gdt_segment_descriptor,
                    _register_snapshot, _window_record,
                    protected_interrupt_entry)


GDT_BASE = 0x500
GDT_LIMIT = 0x77
IDT_BASE = 0x800
IDT_LIMIT = 0x10f
VECTOR = 0x21
GATE_ADDRESS = IDT_BASE + VECTOR * 8
CURRENT_CS = 0x18
STACK_SS = 0x10
TARGET_CS = 0x70
CURRENT_BASE = 0x1a2c0
STACK_BASE = 0x20000
TARGET_BASE = 0x30000
TARGET_IP = 0x0c9e
INITIAL_SP = 0x1200


def segment(base, access, limit=0xffff, flags=0):
    """Encode an eight-byte GDT descriptor independently of the oracle."""
    raw = bytearray(8)
    raw[0:2] = (limit & 0xffff).to_bytes(2, "little")
    raw[2:5] = base.to_bytes(4, "little")[:3]
    raw[5] = access
    raw[6] = ((limit >> 16) & 0x0f) | (flags << 4)
    raw[7] = (base >> 24) & 0xff
    return bytes(raw)


def gate(offset=TARGET_IP, selector=TARGET_CS, access=0x8e, reserved=0):
    raw = bytearray(8)
    raw[0:2] = (offset & 0xffff).to_bytes(2, "little")
    raw[2:4] = selector.to_bytes(2, "little")
    raw[4] = reserved
    raw[5] = access
    raw[6:8] = ((offset >> 16) & 0xffff).to_bytes(2, "little")
    return bytes(raw)


def machine(cpl=0, target_access=0x9b, target_limit=0xffff,
            target_flags=0, target_dpl=None):
    cpu = Uc(UC_ARCH_X86, UC_MODE_16)
    cpu.mem_map(0, 0x100000)
    gdt = bytearray(GDT_LIMIT + 1)
    caller_dpl = cpl
    if target_dpl is None:
        target_dpl = cpl
    gdt[CURRENT_CS:CURRENT_CS + 8] = segment(
        CURRENT_BASE, 0x9b if caller_dpl == 0 else 0xfb)
    gdt[STACK_SS:STACK_SS + 8] = segment(
        STACK_BASE, 0x93 if caller_dpl == 0 else 0xf3)
    gdt[TARGET_CS:TARGET_CS + 8] = segment(
        TARGET_BASE, (target_access & 0x9f) | (target_dpl << 5),
        limit=target_limit, flags=target_flags)
    cpu.mem_write(GDT_BASE, bytes(gdt))
    cpu.mem_write(IDT_BASE, bytes(IDT_LIMIT + 1))
    cpu.mem_write(GATE_ADDRESS, gate(access=0xee if cpl == 3 else 0x8e))
    cpu.mem_write(CURRENT_BASE + 0x2722,
                  bytes.fromhex("b8 10 00 8e d0 bc 00 12 cd 21"))
    cpu.mem_write(TARGET_BASE + TARGET_IP, bytes.fromhex("66 cf"))
    cpu.reg_write(x.UC_X86_REG_GDTR, (0, GDT_BASE, GDT_LIMIT, 0))
    cpu.reg_write(x.UC_X86_REG_IDTR, (0, IDT_BASE, IDT_LIMIT, 0))
    cpu.reg_write(x.UC_X86_REG_CR0, 1)
    cpu.reg_write(x.UC_X86_REG_CS, CURRENT_CS | cpl)
    cpu.reg_write(x.UC_X86_REG_IP, 0x2722)
    cpu.reg_write(x.UC_X86_REG_SS, STACK_SS | cpl)
    cpu.reg_write(x.UC_X86_REG_SP, INITIAL_SP)
    cpu.reg_write(x.UC_X86_REG_EFLAGS, 2)
    return cpu


def step(cpu):
    cs = cpu.reg_read(x.UC_X86_REG_CS)
    ip = cpu.reg_read(x.UC_X86_REG_IP)
    cpu.emu_start((cs << 4) + ip, 0, count=1)


class ProtectedInterruptTests(unittest.TestCase):
    def invoke(self, cpu, transactions):
        ss = cpu.reg_read(x.UC_X86_REG_SS)
        cached_ss = _gdt_segment_descriptor(cpu, ss)
        return protected_interrupt_entry(
            cpu, VECTOR, transactions, 7, cached_ss=cached_ss)

    def test_distinct_16bit_target_dword_frame_if_clear_and_iretd(self):
        cpu = machine()
        # Execute MOV SS and MOV SP so Unicorn has the nonzero hidden SS base.
        step(cpu)
        step(cpu)
        step(cpu)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_IP), 0x272a)
        cached_ss = _gdt_segment_descriptor(cpu, STACK_SS)
        # A loaded SS keeps its cached base even if the backing GDT entry moves.
        cpu.mem_write(GDT_BASE + STACK_SS, segment(0x50000, 0x93))
        # RF is cleared on successful INT retirement and its saved image is zero.
        cpu.reg_write(x.UC_X86_REG_EFLAGS, 0x00010202)

        transactions = []
        before_registers = _register_snapshot(cpu)
        observed = []
        target_bases = []

        def memory(uc, access, address, size, value, user):
            observed.append((access, address, size))

        def interrupt(uc, vector, user):
            self.assertEqual(vector, VECTOR)
            target_bases.append(protected_interrupt_entry(
                uc, vector, transactions, 7, cached_ss=cached_ss))

        cpu.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, memory)
        cpu.hook_add(UC_HOOK_INTR, interrupt)
        step(cpu)  # INT 21h, delegated by Unicorn to the reference hook.
        # This synthetic row validates formatting and architectural state;
        # it does not represent the DOS/Doom retirement count.
        window_row = _window_record(
            7, CURRENT_BASE + 0x272a, b"\xcd\x21",
            before_registers, _register_snapshot(cpu), transactions)

        self.assertEqual(target_bases, [(TARGET_BASE, False)])
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_CS), TARGET_CS)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_IP), TARGET_IP)
        self.assertEqual(window_row["retirement_index"], 7)
        self.assertEqual(window_row["cs_ip"], "0018:272a")
        self.assertEqual(window_row["physical_pc"], "0x0001c9ea")
        self.assertEqual(window_row["instruction_bytes"], "cd21")
        self.assertEqual(window_row["registers_after"]["cs"], "0x00000070")
        self.assertEqual(window_row["registers_after"]["eip"], "0x00000c9e")
        self.assertEqual([access["value"] for access in window_row["data_accesses"][-3:]],
                         ["0x00000202", "0x00000018", "0x0000272c"])
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_SP), INITIAL_SP - 12)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_EFLAGS) & 0x14300, 0)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_EFLAGS) & 0x200, 0)

        frame_address = STACK_BASE + INITIAL_SP - 12
        self.assertEqual(
            cpu.mem_read(frame_address, 12),
            (0x272c).to_bytes(4, "little") +
            CURRENT_CS.to_bytes(4, "little") +
            (0x202).to_bytes(4, "little"))

        gate_low = int.from_bytes(gate()[:4], "little")
        gate_high = int.from_bytes(gate()[4:], "little")
        target_desc = segment(TARGET_BASE, 0x9b)
        expected = [
            (7, 0, GATE_ADDRESS, 4, gate_low),
            (7, 0, GATE_ADDRESS + 4, 4, gate_high),
            (7, 0, GDT_BASE + TARGET_CS, 4,
             int.from_bytes(target_desc[:4], "little")),
            (7, 0, GDT_BASE + TARGET_CS + 4, 4,
             int.from_bytes(target_desc[4:], "little")),
            (7, 1, STACK_BASE + INITIAL_SP - 4, 4, 0x202),
            (7, 1, STACK_BASE + INITIAL_SP - 8, 4, CURRENT_CS),
            (7, 1, frame_address, 4, 0x272c),
        ]
        self.assertEqual(transactions, expected)
        self.assertFalse(any(access == UC_MEM_WRITE and
                             address >= STACK_BASE and address < STACK_BASE + 0x10000
                             for access, address, size in observed))

        step(cpu)  # 66 CF is IRETD in the 16-bit target code segment.
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_CS), CURRENT_CS)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_IP), 0x272c)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_SP), INITIAL_SP)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_EFLAGS) & 0x202, 0x202)
        self.assertEqual(
            [(address, size) for access, address, size in observed
             if access == UC_MEM_READ and frame_address <= address < frame_address + 12],
            [(frame_address, 4), (frame_address + 4, 4),
             (frame_address + 8, 4)])

    def test_p5_sets_clear_code_accessed_bit(self):
        cpu = machine(target_access=0x9a)
        transactions = []
        self.invoke(cpu, transactions)
        self.assertEqual(cpu.mem_read(GDT_BASE + TARGET_CS + 5, 1), b"\x9b")
        self.assertEqual(transactions[-1],
                         (7, 1, GDT_BASE + TARGET_CS + 5, 1, 0x9b))

    def test_saved_eflags_image_and_live_interrupt_mask(self):
        cpu = machine()
        cpu.reg_write(x.UC_X86_REG_EFLAGS, 0x00014302)
        self.invoke(cpu, [])
        frame_address = STACK_BASE + INITIAL_SP - 12
        saved_eflags = int.from_bytes(cpu.mem_read(frame_address + 8, 4), "little")
        self.assertEqual(saved_eflags, 0x00004302)
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_EFLAGS) & 0x14300, 0)

    def test_idt_gdt_code_and_stack_limits_reject_before_frame_writes(self):
        cases = (
            ("short IDT", lambda cpu: cpu.reg_write(
                x.UC_X86_REG_IDTR, (0, IDT_BASE, VECTOR * 8 + 6, 0))),
            ("short GDT", lambda cpu: cpu.reg_write(
                x.UC_X86_REG_GDTR, (0, GDT_BASE, TARGET_CS + 6, 0))),
            ("short code", lambda cpu: cpu.mem_write(
                GDT_BASE + TARGET_CS, segment(TARGET_BASE, 0x9b, limit=0x0c00))),
            ("short stack", lambda cpu: cpu.mem_write(
                GDT_BASE + STACK_SS, segment(STACK_BASE, 0x93, limit=0x11fb))),
            ("unwritable SS", lambda cpu: cpu.mem_write(
                GDT_BASE + STACK_SS, segment(STACK_BASE, 0x91))),
            ("wrong SS privilege", lambda cpu: cpu.mem_write(
                GDT_BASE + STACK_SS, segment(STACK_BASE, 0xb3))),
        )
        for label, mutate in cases:
            with self.subTest(label=label):
                cpu = machine()
                mutate(cpu)
                transactions = []
                with self.assertRaises(ProtectedInterruptFault):
                    self.invoke(cpu, transactions)
                self.assertFalse(any(item[1] for item in transactions))

    def test_invalid_gate_and_target_descriptors_reject_before_frame_writes(self):
        cases = (
            ("reserved gate byte", gate(reserved=1)),
            ("null target selector", gate(selector=0)),
            ("not present gate", gate(access=0x0e)),
            ("target is data", segment(TARGET_BASE, 0x93)),
            ("target not present", segment(TARGET_BASE, 0x1b)),
            ("target 32-bit code", segment(TARGET_BASE, 0xdb, flags=4)),
        )
        for label, replacement in cases:
            with self.subTest(label=label):
                cpu = machine()
                if label in ("reserved gate byte", "null target selector",
                             "not present gate"):
                    cpu.mem_write(GATE_ADDRESS, replacement)
                else:
                    cpu.mem_write(GDT_BASE + TARGET_CS, replacement)
                transactions = []
                with self.assertRaises((ProtectedInterruptFault,
                                        UnsupportedPrivilegeTransition,
                                        UnsupportedProtectedInterrupt)):
                    self.invoke(cpu, transactions)
                self.assertFalse(any(item[1] for item in transactions))

    def test_trap_gate_keeps_interrupt_flag(self):
        cpu = machine()
        cpu.mem_write(GATE_ADDRESS, gate(access=0x8f))
        cpu.reg_write(x.UC_X86_REG_EFLAGS, 0x202)
        self.invoke(cpu, [])
        self.assertEqual((cpu.reg_read(x.UC_X86_REG_CS), cpu.reg_read(x.UC_X86_REG_IP)),
                         (TARGET_CS, TARGET_IP))
        self.assertEqual(cpu.reg_read(x.UC_X86_REG_EFLAGS) & 0x200, 0x200)

    def test_more_privileged_target_without_tss_rejects_before_writes(self):
        # Inner-ring entry reads SS0:ESP0 from the TSS (tb/test_oracle_paging.py
        # covers the full path). With TR never loaded there is no TSS.
        cpu = machine(cpl=3, target_dpl=0)
        transactions = []
        with self.assertRaisesRegex(ProtectedInterruptFault, "TR does not hold a TSS"):
            self.invoke(cpu, transactions)
        self.assertFalse(any(item[1] for item in transactions))


if __name__ == "__main__":
    unittest.main()
