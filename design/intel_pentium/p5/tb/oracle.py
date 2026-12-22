"""Generate independent 16-bit retirement traces, including the next opcode."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys

import ctypes
import mmap

from unicorn import (Uc, UcError, UC_ARCH_X86, UC_MODE_16, UC_MODE_32, UC_PROT_ALL, UC_HOOK_CODE,
                     UC_HOOK_INSN, UC_HOOK_INTR, UC_HOOK_MEM_READ,
                     UC_HOOK_MEM_WRITE, UC_MEM_READ, UC_MEM_WRITE)
from unicorn import x86_const as x
from unicorn.unicorn_const import UC_CTL_TLB_FLUSH

sys.path.insert(0, str(Path(__file__).resolve().parent))
import x87_model  # noqa: E402

ROM_HASH = "ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62"
DEFAULT_INSTRUCTION_BUDGET = 1_700_000
REGS = [x.UC_X86_REG_EAX, x.UC_X86_REG_ECX, x.UC_X86_REG_EDX, x.UC_X86_REG_EBX,
        x.UC_X86_REG_ESP, x.UC_X86_REG_EBP, x.UC_X86_REG_ESI, x.UC_X86_REG_EDI]
REGS_TUPLE = tuple(REGS)
REGISTER_NAMES = (
    "eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi",
    "eip", "eflags", "cs", "ss", "ds", "es", "fs", "gs",
)
REGISTER_IDS = (
    x.UC_X86_REG_EAX, x.UC_X86_REG_ECX, x.UC_X86_REG_EDX,
    x.UC_X86_REG_EBX, x.UC_X86_REG_ESP, x.UC_X86_REG_EBP,
    x.UC_X86_REG_ESI, x.UC_X86_REG_EDI, x.UC_X86_REG_EIP,
    x.UC_X86_REG_EFLAGS, x.UC_X86_REG_CS, x.UC_X86_REG_SS,
    x.UC_X86_REG_DS, x.UC_X86_REG_ES, x.UC_X86_REG_FS,
    x.UC_X86_REG_GS,
)


class ProtectedInterruptFault(RuntimeError):
    """The modeled INT has an architectural fault the oracle does not deliver."""


class UnsupportedReferenceOperation(RuntimeError):
    """The current guest operation is outside the reference model."""


class UnsupportedProtectedInterrupt(UnsupportedReferenceOperation):
    """The descriptor is valid, but its interrupt path is outside this oracle."""


class UnsupportedPrivilegeTransition(UnsupportedProtectedInterrupt):
    """A gate would switch CPL and require the TSS stack path."""


class LinearAddressFault(UnsupportedReferenceOperation):
    """The oracle's own page walk found no present translation."""


try:
    from unicorn.unicorn_py3.unicorn import uclib as _LIB
    from unicorn.unicorn_py3.unicorn import UcContext
except ImportError:  # older binding layout
    from unicorn.unicorn import _uc as _LIB
    from unicorn.unicorn import UcContext


class DualEngine:
    """Two Unicorn engines sharing guest memory: 16-bit and 32-bit code.

    Unicorn 2.1.4 in UC_MODE_16 truncates the emu_start IP to 16 bits, so it
    cannot resume a 32-bit code segment above offset FFFFh. A UC_MODE_32
    engine takes the full EIP. The CPU context moves between the engines when
    the D bit of the current code segment changes, and the entered engine's
    translation cache is flushed because the other engine may have written
    code. Hooks are installed on both engines.
    """

    def __init__(self, size):
        self._buffer = mmap.mmap(-1, size)
        pointer = ctypes.addressof(ctypes.c_char.from_buffer(self._buffer))
        self.engines = (Uc(UC_ARCH_X86, UC_MODE_16), Uc(UC_ARCH_X86, UC_MODE_32))
        for engine in self.engines:
            engine.mem_map_ptr(0, size, UC_PROT_ALL, pointer)
        self.active = self.engines[0]
        self.code32 = False
        # Mirrors CR0.PG; the trace loop refreshes it after every step.
        self.paging = False
        self._size = size
        self._value = ctypes.c_uint64(0)
        self._batches = {}
        self._callbacks = []

    def select(self, code32):
        if code32 == self.code32:
            return
        target = self.engines[int(code32)]
        target.context_restore(self.active.context_save())
        target.ctl_flush_tb()
        if self.paging:
            # The entered engine's softmmu TLB may hold translations from
            # the last time it was active, under an older CR3.
            target._Uc__ctl_w(UC_CTL_TLB_FLUSH)
        self.active, self.code32 = target, code32

    def refresh_paging(self):
        self.paging = bool(self.fast_read(x.UC_X86_REG_CR0) & 0x80000000)

    def _dword(self, address):
        if address + 4 > self._size:
            return None
        return int.from_bytes(self._buffer[address:address + 4], "little")

    def translate(self, linear):
        """Linear to physical through the current page tables, or None.

        Intel 241430-004 ch. 11: 4 KiB pages through CR3, PDE and PTE; a
        PDE with PS=1 maps a 4 MiB page when CR4.PSE=1 (ch. 11 and
        appendix H). This walk has no side effects: Unicorn sets the
        Accessed and Dirty bits itself and reports no hook for them.
        """
        if not self.paging:
            return linear
        return page_walk(self._dword, self.fast_read(x.UC_X86_REG_CR3),
                         self.fast_read(x.UC_X86_REG_CR4), linear)

    def linear_read(self, address, size):
        """Read guest memory by linear address (Unicorn's mem_read is physical)."""
        if not self.paging:
            return self.active.mem_read(address, size)
        data = bytearray()
        while size > 0:
            chunk = min(size, 0x1000 - (address & 0xfff))
            physical = self.translate(address)
            if physical is None:
                raise LinearAddressFault(f"linear {address:08x} is not present")
            data += self.active.mem_read(physical, chunk)
            address += chunk
            size -= chunk
        return data

    def peek(self, address, size):
        """Instruction bytes by linear address for the trace loop's decoding.

        Bytes on a not-present page read as zero: the guest takes #PF when
        it fetches them, and the row is then an exception entry. Zero is not
        a prefix, REP or STI, so it changes no decoding decision.
        """
        if not self.paging:
            return self.active.mem_read(address, size)
        data = bytearray()
        while size > 0:
            chunk = min(size, 0x1000 - (address & 0xfff))
            physical = self.translate(address)
            data += bytes(chunk) if physical is None else self.active.mem_read(physical, chunk)
            address += chunk
            size -= chunk
        return data

    def restore_context_bytes(self, blob, code32):
        """Load a context saved by context_save, possibly in another process."""
        target = self.engines[int(code32)]
        context = UcContext.__new__(UcContext)
        context.__setstate__((blob, len(blob), UC_ARCH_X86,
                              UC_MODE_32 if code32 else UC_MODE_16))
        target.context_restore(context)
        target.ctl_flush_tb()
        target._Uc__ctl_w(UC_CTL_TLB_FLUSH)
        self.active, self.code32 = target, code32
        self.refresh_paging()

    def hook_add(self, *args, **kwargs):
        return tuple(engine.hook_add(*args, **kwargs) for engine in self.engines)

    def hook_read_after(self, callback):
        """UC_HOOK_MEM_READ_AFTER on both engines (value as loaded).

        The Unicorn 2.1.4 Python binding has no handler for this hook type,
        so the C callback is registered directly; its signature is the same
        as UC_HOOK_MEM_READ.
        """
        from unicorn import UC_HOOK_MEM_READ_AFTER
        from unicorn.unicorn_py3.unicorn import HOOK_MEM_ACCESS_CFUNC, uccallback
        handles = []
        for engine in self.engines:
            @uccallback(engine, HOOK_MEM_ACCESS_CFUNC)
            def trampoline(uc, access, address, size, value, key):
                callback(uc, access, address, size, value, None)
            self._callbacks.append(trampoline)
            handles.append(engine._Uc__do_hook_add(UC_HOOK_MEM_READ_AFTER, trampoline, 1, 0))
        return tuple(handles)

    def hook_del(self, handles):
        for engine, handle in zip(self.engines, handles):
            engine.hook_del(handle)

    def ctl_remove_cache(self, *args):
        for engine in self.engines:
            engine.ctl_remove_cache(*args)

    def __getattr__(self, name):
        return getattr(self.active, name)

    # Plain integer registers through the C API: the Python wrapper's
    # per-call register class lookup dominated the oracle's run time.
    _TABLE_REGISTERS = (x.UC_X86_REG_GDTR, x.UC_X86_REG_IDTR, x.UC_X86_REG_LDTR, x.UC_X86_REG_TR)

    def fast_read(self, register):
        if register in self._TABLE_REGISTERS:
            return self.active.reg_read(register)
        # Unicorn writes only the register width; clear stale high bytes.
        self._value.value = 0
        _LIB.uc_reg_read(self.active._uch, register, ctypes.byref(self._value))
        return self._value.value

    def fast_batch(self, ids):
        cache = self._batches.get(ids)
        if cache is None:
            values = (ctypes.c_uint64 * len(ids))()
            regs = (ctypes.c_int * len(ids))(*ids)
            ptrs = (ctypes.c_void_p * len(ids))(
                *[ctypes.addressof(values) + 8 * i for i in range(len(ids))])
            cache = self._batches[ids] = (values, regs, ptrs)
        values, regs, ptrs = cache
        ctypes.memset(values, 0, ctypes.sizeof(values))
        _LIB.uc_reg_read_batch(self.active._uch, regs, ptrs, len(ids))
        return list(values)


class _Counter(ctypes.Structure):
    _fields_ = [("count", ctypes.c_uint64), ("limit", ctypes.c_uint64), ("stop", ctypes.c_void_p)]


def _install_counter(cpu, build_dir):
    """Add the native instruction counter tb/ffwd.c to both engines."""
    source = Path(__file__).with_name("ffwd.c")
    library = Path(build_dir).resolve() / "ffwd.so"
    subprocess.run(["cc", "-O2", "-shared", "-fPIC", "-o", str(library), str(source)], check=True)
    callback = ctypes.cast(ctypes.CDLL(str(library)).ffwd_code, ctypes.c_void_p)
    counter = _Counter(0, 0, ctypes.cast(_LIB.uc_emu_stop, ctypes.c_void_p).value)
    for engine in cpu.engines:
        handle = ctypes.c_size_t()
        status = _LIB.uc_hook_add(engine._uch, ctypes.byref(handle), UC_HOOK_CODE, callback,
                                  ctypes.byref(counter), ctypes.c_uint64(1), ctypes.c_uint64(0))
        if status:
            raise UcError(status)
    return counter


CHECKPOINT_FORMAT = 1
# Unicorn 2.1.4 context blob layout (uc_context header, then CPUX86State),
# measured by writing known values through reg_write and locating them.
_CTX_SEGMENTS = 224     # ES, CS, SS, DS, FS, GS, LDT, TR; 24 bytes each
_CTX_SEGMENT_NAMES = ("es", "cs", "ss", "ds", "fs", "gs", "ldtr", "tr")


def context_segment_caches(blob):
    """Decode QEMU's hidden segment caches from a context_save blob.

    Each SegmentCache is selector (u32), base (u64), limit (u32) and flags
    (u32, the descriptor's high dword bits 8..23 in place).
    """
    caches = {}
    for i, name in enumerate(_CTX_SEGMENT_NAMES):
        offset = _CTX_SEGMENTS + 24 * i
        caches[name] = {
            "selector": int.from_bytes(blob[offset:offset + 4], "little") & 0xffff,
            "base": int.from_bytes(blob[offset + 8:offset + 16], "little") & 0xffffffff,
            "limit": int.from_bytes(blob[offset + 16:offset + 20], "little"),
            "flags": int.from_bytes(blob[offset + 20:offset + 24], "little"),
        }
    return caches


_CHECKPOINT_REGISTERS = (
    ("eax", x.UC_X86_REG_EAX), ("ecx", x.UC_X86_REG_ECX), ("edx", x.UC_X86_REG_EDX),
    ("ebx", x.UC_X86_REG_EBX), ("esp", x.UC_X86_REG_ESP), ("ebp", x.UC_X86_REG_EBP),
    ("esi", x.UC_X86_REG_ESI), ("edi", x.UC_X86_REG_EDI), ("eip", x.UC_X86_REG_EIP),
    ("eflags", x.UC_X86_REG_EFLAGS), ("cr0", x.UC_X86_REG_CR0), ("cr2", x.UC_X86_REG_CR2),
    ("cr3", x.UC_X86_REG_CR3), ("cr4", x.UC_X86_REG_CR4),
    ("dr0", x.UC_X86_REG_DR0), ("dr1", x.UC_X86_REG_DR1), ("dr2", x.UC_X86_REG_DR2),
    ("dr3", x.UC_X86_REG_DR3), ("dr6", x.UC_X86_REG_DR6), ("dr7", x.UC_X86_REG_DR7),
    ("fip", x.UC_X86_REG_FIP), ("fcs", x.UC_X86_REG_FCS), ("fdp", x.UC_X86_REG_FDP), ("fds", x.UC_X86_REG_FDS),
    ("fpcw", x.UC_X86_REG_FPCW), ("fpsw", x.UC_X86_REG_FPSW), ("fptag", x.UC_X86_REG_FPTAG),
)


def checkpoint_registers(uc):
    """Readable architectural state for a checkpoint (the blob is authoritative)."""
    state = {name: uc.reg_read(reg) for name, reg in _CHECKPOINT_REGISTERS}
    for name, reg in (("gdtr", x.UC_X86_REG_GDTR), ("idtr", x.UC_X86_REG_IDTR)):
        _, base, limit, _ = uc.reg_read(reg)
        state[name] = {"base": base, "limit": limit}
    state["segments"] = context_segment_caches(bytes(uc.context_save()))
    state["st"] = [list(uc.reg_read(x.UC_X86_REG_FP0 + i)) for i in range(8)]
    return state


# EAX, EBX, ECX, EDX of CPUID on the P5 (SX948 D1)
CPUID_LEAVES = {0: (1, 0x756e6547, 0x6c65746e, 0x49656e69), 1: (0x517, 0, 0, 0x1bf)}
_PREFIXES = frozenset((0x26, 0x2e, 0x36, 0x3e, 0x64, 0x65, 0x66, 0x67, 0xf0, 0xf2, 0xf3))


def _x87_escape(cpu, pc):
    """(escape byte, ModR/M) of an ESC instruction at pc, (0x9b, 0) for
    WAIT, or None. Prefixes are skipped."""
    for offset in range(15):
        byte = cpu.peek(pc + offset, 1)[0]
        if byte in _PREFIXES:
            continue
        if 0xd8 <= byte <= 0xdf:
            return byte, cpu.peek(pc + offset + 1, 1)[0]
        if byte == 0x9b:
            return byte, 0
        return None
    return None


def _x87_state(cpu):
    """FCW, FSW, tag word and the physical registers R0..R7 as 80-bit values."""
    regs = []
    for i in range(8):
        mant, high = cpu.reg_read(x.UC_X86_REG_FP0 + i)
        regs.append((high << 64) | mant)
    return (cpu.reg_read(x.UC_X86_REG_FPCW), cpu.reg_read(x.UC_X86_REG_FPSW),
            cpu.reg_read(x.UC_X86_REG_FPTAG), regs)
# x87 escapes that only move control state; anything else is arithmetic,
# a load/store of data, or a transcendental.
_X87_CONTROL = frozenset(("fninit", "finit", "fldcw", "fnstcw", "fstcw", "fnstsw", "fstsw",
                          "fnclex", "fclex", "wait", "fwait", "fnstenv", "fstenv", "fldenv",
                          "fnsave", "fsave", "frstor", "fnop", "fdecstp", "fincstp",
                          "ffree", "fsetpm", "fneni", "fndisi"))
_SYSTEM_ONE_BYTE = {0xcc: "int3", 0xcd: "int", 0xce: "into", 0xcf: "iret", 0xf4: "hlt",
                    0xfa: "cli", 0xfb: "sti", 0x9b: "wait", 0xe4: "in", 0xe5: "in",
                    0xec: "in", 0xed: "in", 0xe6: "out", 0xe7: "out", 0xee: "out",
                    0xef: "out", 0x9c: "pushf", 0x9d: "popf", 0x6c: "ins", 0x6d: "ins",
                    0x6e: "outs", 0x6f: "outs"}
_SYSTEM_TWO_BYTE = frozenset((
    "lgdt", "lidt", "sgdt", "sidt", "lldt", "sldt", "ltr", "str", "lmsw", "smsw",
    "clts", "invd", "wbinvd", "invlpg", "cpuid", "rdtsc", "rdmsr", "wrmsr", "verr",
    "verw", "lar", "lsl", "rsm", "ud2", "rdpmc"))


class GuestStats:
    """Milestones and opcode histograms for the Quake discovery report.

    Retirement indices use the archive's convention (zero-based, REP
    grouped). Mnemonics come from Capstone, independent of the oracle.
    """

    def __init__(self, signatures=None):
        from capstone import Cs, CS_ARCH_X86, CS_MODE_16, CS_MODE_32
        self._cs = (Cs(CS_ARCH_X86, CS_MODE_16), Cs(CS_ARCH_X86, CS_MODE_32))
        self._names = {}
        self.signatures = dict(signatures or {})
        self.milestones = {}
        self.x87 = {}
        self.x87_cpl3 = {}
        self.system = {}
        self.exceptions = {}
        self.interrupts = {}
        self.cr0_bits_seen = 0
        self.cr4_bits_seen = 0
        self.execs = []
        self.text_writes = 0
        self.crtc_start_writes = 0
        self.mode_sets = []

    def _mark(self, key, index):
        self.milestones.setdefault(key, index)

    def mnemonic(self, code, code32):
        key = (bytes(code), code32)
        name = self._names.get(key)
        if name is None:
            insn = next(self._cs[int(code32)].disasm(bytes(code), 0), None)
            name = self._names[key] = (insn.mnemonic if insn else "(bad)")
        return name

    def retire(self, index, pc, code, code32, cr0, cr4, cpl, vm86, cs_changed):
        self.cr0_bits_seen |= cr0
        self.cr4_bits_seen |= cr4
        if cr0 & 1:
            self._mark("first_protected_mode", index)
        if cr0 & 0x80000000:
            self._mark("first_paging", index)
        if code32:
            self._mark("first_code32", index)
        if cpl == 3 and cr0 & 1 and not vm86:
            self._mark("first_cpl3", index)
        if cs_changed:
            for name, signature in self.signatures.items():
                if bytes(code[:len(signature)]) == signature:
                    self._mark(f"entry_{name}", index)
        offset = 0
        while offset < 4 and code[offset] in _PREFIXES:
            offset += 1
        opcode = code[offset]
        if 0xd8 <= opcode <= 0xdf or opcode == 0x9b:
            name = self.mnemonic(code, code32)
            self.x87[name] = self.x87.get(name, 0) + 1
            self._mark("first_x87", index)
            if cpl == 3:
                self.x87_cpl3[name] = self.x87_cpl3.get(name, 0) + 1
                self._mark("first_x87_cpl3", index)
            if name not in _X87_CONTROL:
                self._mark("first_x87_arithmetic", index)
                if cpl == 3:
                    self._mark("first_x87_arithmetic_cpl3", index)
        elif opcode == 0x0f:
            name = self.mnemonic(code, code32)
            if name == "mov":
                name = self._control_move(code, offset)
            if name in _SYSTEM_TWO_BYTE or name.startswith("mov ") or name == "(bad)":
                self.system[name] = self.system.get(name, 0) + 1
                self._mark(f"first_{name.replace(' ', '_').replace(',', '_')}", index)
        elif opcode in _SYSTEM_ONE_BYTE:
            name = _SYSTEM_ONE_BYTE[opcode]
            self.system[name] = self.system.get(name, 0) + 1

    @staticmethod
    def _control_move(code, offset):
        second = code[offset + 1]
        register = (code[offset + 2] >> 3) & 7
        kind = {0x20: "mov r,cr", 0x22: "mov cr,r", 0x21: "mov r,dr", 0x23: "mov dr,r",
                0x24: "mov r,tr", 0x26: "mov tr,r"}.get(second)
        return f"{kind}{register}" if kind else "mov"

    def interrupt(self, index, vector, kind, mode, ax, cpl):
        key = f"{kind} {mode} {vector:02x}"
        if kind == "int" and vector in (0x10, 0x21, 0x31, 0x2f, 0x67, 0x15):
            key += f" ah={ax >> 8:02x}"
            if vector == 0x31:
                key = f"{kind} {mode} 31 ax={ax:04x}"
        self.interrupts[key] = self.interrupts.get(key, 0) + 1
        if kind == "exception":
            name = f"{vector:02x} cpl{cpl} {mode}"
            self.exceptions[name] = self.exceptions.get(name, 0) + 1
            self._mark(f"first_exception_{vector:02x}", index)
        if kind == "int" and vector == 0x10 and ax >> 8 == 0:
            self.mode_sets.append((index, ax & 0xff))
            if ax & 0x7f == 0x13:
                self._mark("first_mode13h_set", index)
        if kind == "int" and vector == 0x10 and ax >> 8 in (0x0e, 0x09, 0x0a, 0x13):
            self.text_writes += 1
            self._mark("first_bios_text", index)
            if "first_cpl3" in self.milestones:
                self._mark("first_bios_text_after_cpl3", index)

    def port_write(self, index, port, value, last_crtc_index):
        if port == 0x3d4 and value in (0x0c, 0x0d):
            self.crtc_start_writes += 1
            if "first_mode13h_set" in self.milestones:
                self._mark("first_crtc_start_address_after_mode13h", index)

    def state(self):
        return {key: value for key, value in self.__dict__.items()
                if key not in ("_cs", "_names", "signatures")}

    def load(self, state):
        for key, value in state.items():
            setattr(self, key, value)

    def brief(self):
        return " ".join(f"{k}={v}" for k, v in sorted(self.milestones.items(), key=lambda i: i[1]))[-400:]

    def summary(self):
        return {
            "milestones": dict(sorted(self.milestones.items(), key=lambda i: i[1])),
            "x87_histogram": dict(sorted(self.x87.items(), key=lambda i: -i[1])),
            "x87_cpl3_histogram": dict(sorted(self.x87_cpl3.items(), key=lambda i: -i[1])),
            "system_histogram": dict(sorted(self.system.items(), key=lambda i: -i[1])),
            "exceptions": self.exceptions,
            "interrupts": dict(sorted(self.interrupts.items(), key=lambda i: -i[1])),
            "cr0_bits_seen": f"0x{self.cr0_bits_seen:08x}",
            "cr4_bits_seen": f"0x{self.cr4_bits_seen:08x}",
            "execs": self.execs,
            "bios_text_calls": self.text_writes,
            "crtc_start_address_writes": self.crtc_start_writes,
            "video_mode_sets": self.mode_sets,
        }


_CAPSTONE32 = None


def _code32_flag_mask(code):
    """Defined-flag mask for an instruction in 32-bit code.

    Capstone, an independent disassembler, names the instruction. Flags that
    Intel 241430-004 ch. 25 leaves undefined are excluded. The RTL follows
    QEMU for undefined shift, multiply and logic flags, so those stay checked.
    """
    global _CAPSTONE32
    if _CAPSTONE32 is None:
        from capstone import Cs, CS_ARCH_X86, CS_MODE_32
        _CAPSTONE32 = Cs(CS_ARCH_X86, CS_MODE_32)
    insn = next(_CAPSTONE32.disasm(bytes(code), 0), None)
    name = insn.mnemonic if insn else ""
    if name in ("bt", "bts", "btr", "btc"):
        return 0xf76b
    if name in ("bsf", "bsr"):
        return 0xf76a
    if name in ("aam", "aad", "daa", "das", "aaa", "aas"):
        return 0xf72a
    return 0xffff


def write_start(output_dir, name, state, memory):
    """Processor and display state for tb_replay.sv to start a resumed archive.

    NAME.start holds hexadecimal words in the order the bench reads them;
    NAME.ram is the binary memory image.
    """
    r = state["registers"]
    s = r["segments"]
    words = [state["index"], state["total_accesses"]]
    words += [r[k] for k in ("eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi", "eip", "eflags",
                             "cr0", "cr2", "cr3", "cr4", "dr0", "dr1", "dr2", "dr3", "dr6", "dr7")]
    for k in ("es", "cs", "ss", "ds", "fs", "gs", "ldtr", "tr"):
        words += [s[k]["selector"], s[k]["base"], s[k]["limit"], s[k]["flags"]]
    for k in ("gdtr", "idtr"):
        words += [r[k]["base"], r[k]["limit"]]
    words += [r[k] for k in ("fpcw", "fpsw", "fptag", "fip", "fcs", "fdp", "fds")]
    words += [high << 64 | low for low, high in r["st"]]
    v = state.get("video")
    if v:
        words += [v[k] for k in ("seq_index", "crtc_index", "map", "mode", "start", "dac_write", "dac_phase")] + v["dac"]
    (output_dir / f"{name}.start").write_text("\n".join(f"{w:x}" for w in words) + "\n")
    (output_dir / f"{name}.ram").write_bytes(memory)


class ReferenceTraceArchive:
    """Stream a full legacy-format reference trace to disk."""

    def __init__(self, output_dir, name):
        self.output_dir = Path(output_dir)
        self.name = name
        self.rows_path = self.output_dir / f".{name}.trace.rows.tmp"
        self.mem_path = self.output_dir / f".{name}.mem.tmp"
        self.rows = self.rows_path.open("w")
        self.memory = self.mem_path.open("w")
        self.row_count = 0
        self.transaction_count = 0

    @staticmethod
    def _format_row(values):
        return " ".join(f"{value:x}" for value in values) + "\n"

    def append(self, row, accesses):
        self.rows.write(self._format_row(row))
        for access in accesses:
            self.memory.write(self._format_row(access))
            self.transaction_count += 1
        self.row_count += 1

    def finish(self, rom, stop_pc, stop_opcode, status):
        self.rows.close()
        self.memory.close()
        trace_tmp = self.output_dir / f".{self.name}.trace.tmp"
        with trace_tmp.open("w") as trace:
            trace.write(f"{self.row_count} {stop_pc:x} {stop_opcode:x}\n")
            with self.rows_path.open("r") as rows:
                shutil.copyfileobj(rows, trace, length=1024 * 1024)
        trace_tmp.replace(self.output_dir / f"{self.name}.trace")
        self.mem_path.replace(self.output_dir / f"{self.name}.mem")
        (self.output_dir / f"{self.name}.hex").write_text(
            "".join(f"{byte:02x}\n" for byte in rom))
        self.rows_path.unlink()
        status.update({
            "archive_rows": self.row_count,
            "archive_memory_transactions": self.transaction_count,
            "archive_trace": f"{self.name}.trace",
            "archive_memory": f"{self.name}.mem",
        })
        (self.output_dir / f"{self.name}.status.json").write_text(
            json.dumps(status, indent=2, sort_keys=True) + "\n")


class _LazyFile:
    """A text file created on the first write, so legacy archives gain no files."""

    def __init__(self, path):
        self.path = Path(path)
        self.stream = None

    def remove_stale(self):
        try:
            self.path.unlink()
        except FileNotFoundError:
            pass

    def write(self, text):
        if self.stream is None:
            self.stream = self.path.open("w")
        self.stream.write(text)

    def close(self):
        if self.stream is not None:
            self.stream.close()
            self.stream = None


def _decode_segment_descriptor(selector, address, raw):
    limit = int.from_bytes(raw[0:2], "little") | ((raw[6] & 0x0f) << 16)
    if raw[6] & 0x80:
        limit = (limit << 12) | 0xfff
    base = int.from_bytes(raw[2:5] + raw[7:8], "little")
    return {"selector": selector, "address": address, "raw": raw,
            "base": base, "limit": limit, "access": raw[5], "flags": raw[6]}


def _gdt_segment_descriptor(uc, selector):
    """Read descriptor contents without inventing a bus transaction.

    Unicorn does not expose hidden SS cache fields. This snapshot is taken
    immediately after MOV/POP/LSS SS by the trace loop and used until SS reloads.
    """
    _, table_base, table_limit, _ = uc.reg_read(x.UC_X86_REG_GDTR)
    if selector & 4:
        raise UnsupportedProtectedInterrupt("LDT segment descriptors are not modeled")
    index = selector & 0xfff8
    if index == 0 or index + 7 > table_limit:
        raise ProtectedInterruptFault(f"SS selector {selector:04x} is outside the GDT")
    address = table_base + index
    return _decode_segment_descriptor(selector, address, uc.mem_read(address, 8))


def _register_snapshot(uc):
    """Return named full-width register locations for a trace-window row."""
    return {name: uc.reg_read(register) for name, register in
            zip(REGISTER_NAMES, REGISTER_IDS)}


def _window_record(index, pc, instruction_bytes, before, after, accesses):
    """Format one bounded diagnostic row without changing the legacy trace."""
    cs = before["cs"]
    ip = before["eip"] & 0xffff
    return {
        "retirement_index": index,
        "cs_ip": f"{cs:04x}:{ip:04x}",
        "physical_pc": f"0x{pc:08x}",
        "instruction_bytes": instruction_bytes.hex(),
        "registers_before": {key: f"0x{value:08x}" for key, value in before.items()},
        "registers_after": {key: f"0x{value:08x}" for key, value in after.items()},
        "data_accesses": [
            {"order": order, "kind": "write" if write else "read",
             "address": f"0x{address:08x}", "size": size,
             "value": f"0x{value & ((1 << (size * 8)) - 1):0{size * 2}x}"}
            for order, (_, write, address, size, value) in enumerate(accesses)
        ],
    }


def page_walk(read_dword, cr3, cr4, linear):
    """Linear to physical through 32-bit page tables, or None if not present.

    Intel 241430-004 ch. 11 (paging): CR3 selects the page directory, bits
    31..22 index the PDE and bits 21..12 the PTE. A PDE with PS=1 maps a
    4 MiB page when CR4.PSE=1 (appendix H). No Accessed/Dirty side effects.
    """
    linear &= 0xffffffff
    pde = read_dword((cr3 & 0xfffff000) | ((linear >> 20) & 0xffc))
    if pde is None or not pde & 1:
        return None
    if pde & 0x80 and cr4 & 0x10:
        return (pde & 0xffc00000) | (linear & 0x3fffff)
    pte = read_dword((pde & 0xfffff000) | ((linear >> 10) & 0xffc))
    if pte is None or not pte & 1:
        return None
    return (pte & 0xfffff000) | (linear & 0xfff)


class _GuestMemory:
    """Linear-address reads and writes for interrupt entry.

    Unicorn's mem_read/mem_write take physical addresses. Each transfer is
    split at 4 KiB page boundaries; the logged address is the physical
    address of the first byte.
    """

    def __init__(self, uc):
        self.uc = uc
        self.paging = bool(uc.reg_read(x.UC_X86_REG_CR0) & 0x80000000)
        self.cr3 = uc.reg_read(x.UC_X86_REG_CR3)
        self.cr4 = uc.reg_read(x.UC_X86_REG_CR4)

    def _dword(self, address):
        try:
            return int.from_bytes(self.uc.mem_read(address, 4), "little")
        except UcError:
            return None

    def translate(self, linear):
        if not self.paging:
            return linear & 0xffffffff
        return page_walk(self._dword, self.cr3, self.cr4, linear)

    def _pieces(self, linear, size):
        while size > 0:
            chunk = min(size, 0x1000 - (linear & 0xfff))
            physical = self.translate(linear)
            if physical is None:
                raise UnsupportedProtectedInterrupt(
                    f"interrupt entry touches non-present linear {linear:08x} (nested #PF)")
            yield physical, chunk
            linear += chunk
            size -= chunk

    def read(self, linear, size):
        data = bytearray()
        first = None
        for physical, chunk in self._pieces(linear, size):
            first = physical if first is None else first
            data += self.uc.mem_read(physical, chunk)
        return first, bytes(data)

    def write(self, linear, data):
        first = None
        offset = 0
        for physical, chunk in self._pieces(linear, len(data)):
            first = physical if first is None else first
            self.uc.mem_write(physical, bytes(data[offset:offset + chunk]))
            offset += chunk
        return first


# Unicorn 2.1.4 keeps QEMU's pending exception error code here (measured
# with #GP(1234h) from MOV DS and #PF(2) from a supervisor write).
_CTX_ERROR_CODE = 5424
# Vectors that push an error code: Intel 241430-004 ch. 14, table 14-6.
ERROR_CODE_VECTORS = frozenset((8, 10, 11, 12, 13, 14, 17))


def context_error_code(blob):
    return int.from_bytes(blob[_CTX_ERROR_CODE:_CTX_ERROR_CODE + 4], "little")


# QEMU's CPUX86State.old_exception ("exception in flight"), measured: it
# changes from -1 to 14 when a #PF reaches the hook.
_CTX_OLD_EXCEPTION = 5536


def end_exception_delivery(uc):
    """Mark the exception delivered, as QEMU's do_interrupt_all does.

    Unicorn 2.1.4 hands protected-mode exceptions to UC_HOOK_INTR and never
    runs QEMU's delivery, so old_exception keeps the vector. The next
    contributory fault or #PF is then raised as #DF (QEMU check_exception;
    Intel 241430-004 ch. 14, double-fault conditions). Measured: a second
    #PF became vector 8. Clearing it after a successful entry restores the
    architectural rule, which only applies to faults during delivery.
    """
    context = uc.context_save()
    address = ctypes.cast(context.context, ctypes.c_void_p).value + _CTX_OLD_EXCEPTION
    field = ctypes.c_int32.from_address(address)
    if field.value != -1:
        field.value = -1
        uc.context_restore(context)


def _cache_descriptor(cache):
    """A hidden segment cache in the _decode_segment_descriptor layout."""
    flags = cache["flags"]
    return {"selector": cache["selector"], "address": None, "raw": None,
            "base": cache["base"], "limit": cache["limit"],
            "access": (flags >> 8) & 0xff, "flags": (flags >> 16) & 0xff}


def _read_descriptor(memory, uc, selector, transactions, instruction_index, what):
    """Fetch a GDT or LDT descriptor as two logged dword reads."""
    if selector & 4:
        cache = context_segment_caches(bytes(uc.context_save()))["ldtr"]
        if cache["selector"] & 0xfffc == 0:
            raise ProtectedInterruptFault(f"{what} selector {selector:04x} names a null LDT")
        table, limit = cache["base"], cache["limit"]
    else:
        _, table, limit, _ = uc.reg_read(x.UC_X86_REG_GDTR)
    index = selector & 0xfff8
    if index + 7 > limit:
        raise ProtectedInterruptFault(f"{what} selector {selector:04x} is outside its table")
    linear = table + index
    raw = b""
    physical = None
    for offset in (0, 4):
        address, data = memory.read(linear + offset, 4)
        physical = address if physical is None else physical
        transactions.append((instruction_index, 0, address, 4, int.from_bytes(data, "little")))
        raw += data
    descriptor = _decode_segment_descriptor(selector, physical, raw)
    descriptor["linear"] = linear
    return descriptor


def _set_segment_cache(uc, index, selector, base, limit, flags):
    """Write one QEMU SegmentCache (_CTX_SEGMENTS layout) into the CPU state."""
    context = uc.context_save()
    address = ctypes.cast(context.context, ctypes.c_void_p).value + _CTX_SEGMENTS + 24 * index
    ctypes.c_uint32.from_address(address).value = selector
    ctypes.c_uint64.from_address(address + 8).value = base
    ctypes.c_uint32.from_address(address + 16).value = limit
    ctypes.c_uint32.from_address(address + 20).value = flags
    uc.context_restore(context)


def _load_inner_stack(uc, ss, esp, big_stack, descriptor=None):
    """Load SS:ESP for a more privileged level through Unicorn's own loader.

    Unicorn's reg_write(SS) checks RPL and DPL against the current CPL, so a
    ring 3 caller cannot name a ring 0 stack. With CR0.PE briefly clear the
    write takes the real-mode path, whose cache has DPL 0, which sets CPL 0
    (QEMU cpu_x86_load_seg_cache). The protected-mode reload that follows
    loads the real descriptor and sets CPL from its DPL.
    """
    cr0 = uc.reg_read(x.UC_X86_REG_CR0)
    uc.reg_write(x.UC_X86_REG_CR0, cr0 & ~1)
    uc.reg_write(x.UC_X86_REG_SS, ss & 0xfffc)
    uc.reg_write(x.UC_X86_REG_CR0, cr0)
    uc.reg_write(x.UC_X86_REG_SS, ss)
    if descriptor is not None:
        # Measured (Quake under CWSDPMI, CR0 = E0000019h): with paging on the
        # protected-mode reg_write(SS) can leave the real-mode cache (base
        # selector*16) in place. Install the descriptor's cache then; the CS
        # load that follows recomputes QEMU's SS32/ADDSEG flags from it.
        raw = descriptor["raw"]
        e1 = int.from_bytes(raw[0:4], "little")
        e2 = int.from_bytes(raw[4:8], "little")
        base = (e1 >> 16) | ((e2 & 0xff) << 16) | (e2 & 0xff000000)
        limit = (e1 & 0xffff) | (e2 & 0xf0000)
        if e2 & 0x800000:
            limit = (limit << 12) | 0xfff
        cache = context_segment_caches(bytes(uc.context_save()))["ss"]
        if (cache["selector"], cache["base"], cache["limit"], cache["flags"]) != (ss, base, limit, e2):
            _set_segment_cache(uc, 2, ss, base, limit, e2)
    if big_stack:
        uc.reg_write(x.UC_X86_REG_ESP, esp)
    else:
        uc.reg_write(x.UC_X86_REG_SP, esp & 0xffff)


def protected_interrupt_entry(uc, vector, transactions, instruction_index,
                              cached_ss=None, *, kind="int", error_code=None, int_length=2):
    """Enter an interrupt, trap or exception through a protected-mode IDT gate.

    Architectural basis: Intel Pentium Processor Family Developer's Manual,
    vol. 3, order 241430-004 (July 1995), ch. 14 §§14.6-14.7 (interrupt and
    trap gates, stack switching, error codes) and the INT pseudo-code in
    ch. 25 pp. 25-173..177. Rules applied, all checked before any write:

    * The IDT limit must cover the gate. Gate types 6/7 (16-bit) and E/F
      (32-bit) are interrupt/trap gates; task gates (5) are not modeled.
    * INT n, INT3 and INTO (`kind == "int"`) need gate DPL >= CPL;
      exceptions and external interrupts ignore gate DPL.
    * The target code descriptor (GDT or LDT) must be present code with
      DPL <= CPL. A nonconforming target with DPL < CPL switches to the
      stack of level DPL from the current 32-bit (or 16-bit) TSS:
      ESP0/SS0 at TSS+4/+8 (+8 per level), SP/SS at +2/+4 (+4 per level).
      The new SS must have RPL = DPL, descriptor DPL = DPL, and be a
      present writable data segment.
    * The frame on the new stack is SS, ESP (outer level only), EFLAGS,
      CS, EIP, then the error code for vectors 8, 10..14 and 17 when they
      come from an exception. A 32-bit gate pushes dwords, a 16-bit gate
      words. CS and SS are zero-extended, as QEMU writes them.
    * Both gate kinds clear TF, NT, RF and VM; an interrupt gate also
      clears IF. The saved EFLAGS image has RF clear.
    * CS.RPL becomes the new CPL. P5 sets a clear Accessed bit in a loaded
      descriptor (ch. 11 p. 11-14, ch. 23 §23.2.16).

    The current SS comes from `cached_ss` if given (tests), otherwise from
    Unicorn's hidden segment cache. Descriptor tables and stacks are linear
    addresses and pass through the page tables; logged transfers carry the
    physical address of their first byte. Unicorn reports the faulting EIP
    for exceptions and the next EIP for INT n; that EIP is pushed.
    """
    if not (uc.reg_read(x.UC_X86_REG_CR0) & 1):
        raise ValueError("protected_interrupt_entry requires CR0.PE=1")
    if uc.reg_read(x.UC_X86_REG_EFLAGS) & 0x20000:
        raise UnsupportedProtectedInterrupt("VM86 interrupt entry is outside this oracle")
    memory = _GuestMemory(uc)
    caches = context_segment_caches(bytes(uc.context_save()))
    cpl = caches["cs"]["selector"] & 3

    _, idt_base, idt_limit, _ = uc.reg_read(x.UC_X86_REG_IDTR)
    gate_offset = vector * 8
    if gate_offset + 7 > idt_limit:
        raise ProtectedInterruptFault(f"IDT limit excludes vector {vector:02x}")
    gate = b""
    for offset in (0, 4):
        address, data = memory.read(idt_base + gate_offset + offset, 4)
        transactions.append((instruction_index, 0, address, 4, int.from_bytes(data, "little")))
        gate += data
    gate_access = gate[5]
    gate_type = gate_access & 0x1f
    if gate_type == 0x05:
        raise UnsupportedProtectedInterrupt(f"IDT vector {vector:02x} is a task gate")
    # ASSUMPTION (kept from the Doom oracle): a nonzero gate byte 4 stops
    # the oracle. QEMU ignores the byte; no guest has been seen to set it.
    if gate[4] != 0 or gate_type not in (0x06, 0x07, 0x0e, 0x0f):
        raise ProtectedInterruptFault(f"IDT vector {vector:02x} is not an interrupt/trap gate")
    gate32 = bool(gate_type & 0x08)
    trap = bool(gate_type & 0x01)
    if kind == "int" and ((gate_access >> 5) & 3) < cpl:
        # Intel 241430-004 INT pseudo-code: #GP(vector * 8 + 2), raised as a
        # fault on the INT instruction after the gate read. QEMU does the
        # same (do_interrupt_protected). Unicorn has already advanced EIP.
        uc.reg_write(x.UC_X86_REG_EIP, (uc.reg_read(x.UC_X86_REG_EIP) - int_length) & 0xffffffff)
        return protected_interrupt_entry(uc, 13, transactions, instruction_index, cached_ss,
                                         kind="exception", error_code=vector * 8 + 2)
    if not gate_access & 0x80:
        raise ProtectedInterruptFault(f"IDT vector {vector:02x} gate is not present")

    target_selector = int.from_bytes(gate[2:4], "little")
    if target_selector & 0xfffc == 0:
        raise ProtectedInterruptFault("interrupt gate has a null code selector")
    target = _read_descriptor(memory, uc, target_selector, transactions,
                              instruction_index, "target")
    access = target["access"]
    if not access & 0x10 or not access & 0x08:
        raise ProtectedInterruptFault("interrupt target is not a code segment")
    if not access & 0x80:
        raise ProtectedInterruptFault("interrupt target code segment is not present")
    target_dpl = (access >> 5) & 3
    if target_dpl > cpl:
        raise ProtectedInterruptFault("interrupt target is less privileged than caller")
    new_cpl = cpl if access & 0x04 else target_dpl
    target_ip = int.from_bytes(gate[0:2] + (gate[6:8] if gate32 else b"\0\0"), "little")
    if target_ip > target["limit"] or (not target["flags"] & 0x40 and target_ip > 0xffff):
        raise ProtectedInterruptFault("interrupt target offset exceeds the code limit")

    flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xffffffff
    old_cs = caches["cs"]["selector"]
    old_eip = uc.reg_read(x.UC_X86_REG_EIP) & 0xffffffff
    old_ss = caches["ss"]["selector"]
    old_esp = uc.reg_read(x.UC_X86_REG_ESP) & 0xffffffff
    push_error = kind == "exception" and vector in ERROR_CODE_VECTORS
    if push_error and error_code is None:
        error_code = context_error_code(bytes(uc.context_save()))

    if new_cpl < cpl:
        tss = caches["tr"]
        tss_type = (tss["flags"] >> 8) & 0x0f
        if tss_type not in (0x09, 0x0b, 0x01, 0x03):
            raise ProtectedInterruptFault("TR does not hold a TSS")
        tss32 = bool(tss_type & 0x08)
        esp_offset, ss_offset, esp_size = (
            (4 + 8 * new_cpl, 8 + 8 * new_cpl, 4) if tss32 else (2 + 4 * new_cpl, 4 + 4 * new_cpl, 2))
        if ss_offset + 1 > tss["limit"]:
            raise ProtectedInterruptFault("TSS limit excludes the inner stack pointer")
        address, data = memory.read(tss["base"] + esp_offset, esp_size)
        new_sp = int.from_bytes(data, "little")
        transactions.append((instruction_index, 0, address, esp_size, new_sp))
        address, data = memory.read(tss["base"] + ss_offset, 2)
        new_ss = int.from_bytes(data, "little")
        transactions.append((instruction_index, 0, address, 2, new_ss))
        if new_ss & 0xfffc == 0 or new_ss & 3 != new_cpl:
            raise ProtectedInterruptFault(f"TSS stack selector {new_ss:04x} is invalid for CPL {new_cpl}")
        stack = _read_descriptor(memory, uc, new_ss, transactions, instruction_index, "stack")
        stack_selector = new_ss
        outer = True
    else:
        if cached_ss is not None:
            if (cached_ss["selector"] & 0xfffc) != (old_ss & 0xfffc):
                raise ValueError("cached SS descriptor does not match the current SS selector")
            stack = cached_ss
        else:
            stack = _cache_descriptor(caches["ss"])
        stack_selector = old_ss
        new_sp = old_esp
        outer = False
    stack_access = stack["access"]
    if (not stack_access & 0x10 or stack_access & 0x08 or
            not stack_access & 0x02 or not stack_access & 0x80):
        raise ProtectedInterruptFault("interrupt stack is not a present writable data segment")
    if ((stack_access >> 5) & 3) != new_cpl or (stack_selector & 3) != new_cpl:
        raise ProtectedInterruptFault("interrupt stack privilege does not match the new CPL")
    # The B bit selects ESP for a 32-bit stack, SP otherwise.
    big_stack = bool(stack["flags"] & 0x40)
    sp_mask = 0xffffffff if big_stack else 0xffff
    sp = new_sp & sp_mask
    width = 4 if gate32 else 2
    saved_flags = flags & ~0x10000  # RF is not copied into the frame.
    values = ([old_ss, old_esp] if outer else []) + [saved_flags, old_cs, old_eip]
    if push_error:
        values.append(error_code)
    stack_limit = stack["limit"]
    expand_down = bool(stack_access & 0x04)
    frame_offsets = []
    for _ in values:
        sp = (sp - width) & sp_mask
        end = sp + width - 1
        if expand_down:
            in_limit = sp > stack_limit and end <= sp_mask
        else:
            in_limit = end <= stack_limit
        if not in_limit:
            raise ProtectedInterruptFault("interrupt frame exceeds the stack limit")
        frame_offsets.append(sp)
    value_mask = (1 << (8 * width)) - 1
    for offset in frame_offsets:  # Probe every page before the first write.
        memory.read(stack["base"] + offset, width)

    for offset, value in zip(frame_offsets, values):
        value &= value_mask
        address = memory.write(stack["base"] + offset, value.to_bytes(width, "little"))
        transactions.append((instruction_index, 1, address, width, value))
    for descriptor in ((stack, target) if outer else (target,)):
        if not descriptor["access"] & 1:
            descriptor["access"] |= 1
            address = memory.write(descriptor["linear"] + 5, bytes((descriptor["access"],)))
            transactions.append((instruction_index, 1, address, 1, descriptor["access"]))

    target_cs = (target_selector & 0xfffc) | new_cpl
    if outer:
        _load_inner_stack(uc, stack_selector, sp, big_stack, stack)
    elif big_stack:
        uc.reg_write(x.UC_X86_REG_ESP, sp)
    else:
        uc.reg_write(x.UC_X86_REG_SP, sp)
    uc.reg_write(x.UC_X86_REG_EFLAGS, flags & ~(0x34100 if trap else 0x34300))
    if target_cs != old_cs or outer:
        uc.reg_write(x.UC_X86_REG_CS, target_cs)
    uc.reg_write(x.UC_X86_REG_EIP, target_ip)
    if kind == "exception":
        end_exception_delivery(uc)
    return target["base"], bool(target["flags"] & 0x40)


def generate(rom, name, response, stop, vga=None, drive=None, *,
             instruction_budget=DEFAULT_INSTRUCTION_BUDGET,
             output_dir=Path("work"), trace_window=None, explore=False,
             record_reference=False, stop_code32=False, timer=False,
             resume=None, save_states=(), save_state_every=None, state_dir=None,
             progress=None, stats=None, state_at_end=False, fast_forward=False):
    """Run one BIOS fixture, optionally emitting a bounded diagnostic window.

    A retirement index is zero-based: index 0 is the first executed opcode.
    REP iterations keep the legacy one-row grouping and count as one index.
    In exploration mode the full trace and memory log are not retained; only
    rows in [window_start, window_start + window_count) are written to JSONL.
    Reference recording streams the legacy trace and memory formats to disk,
    allowing later prefix exports without another Unicorn execution. It may
    also capture that same bounded JSONL window in the same execution.

    Address convention (tb/README_paging_reference.md): row PCs are linear
    (code-segment base + EIP); memory transfers carry the physical address
    of their first byte, as Unicorn's memory hooks report it. Page-walk
    reads and Accessed/Dirty writes are not transfers: Unicorn makes them
    without hooks.

    fast_forward (exploration only) lets Unicorn run natively between timer
    ticks, interrupts and exceptions, to reach a far checkpoint. The normal
    path then executes the interrupted instruction. Differences: every REP
    iteration counts as an instruction, RDTSC reads the host's counter, x87
    transcendentals keep the host libm's rounding. A checkpoint reached this way is a valid start for an
    exact recording, but its index is not that of an exact run.
    """
    output_dir = Path(output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    if instruction_budget <= 0:
        raise ValueError("instruction_budget must be positive")
    if explore and trace_window is None:
        raise ValueError("exploration requires a bounded trace_window")
    if fast_forward and (not explore or not timer):
        raise ValueError("fast_forward requires exploration with the timer")
    if explore and record_reference:
        raise ValueError("exploration windows and full reference recording are separate modes")
    if record_reference and drive is None:
        raise ValueError("full reference recording is reserved for disk runs")
    if trace_window is not None and not (explore or record_reference):
        raise ValueError("trace_window requires exploration or reference recording")
    if trace_window is not None:
        window_start, window_count = trace_window
        if window_start < 0 or window_count <= 0:
            raise ValueError("trace_window requires start >= 0 and count > 0")
        window_end = window_start + window_count
        window_file = (output_dir / f"{name}.window.jsonl").open("w")
    else:
        window_start = window_end = 0
        window_file = None
        if record_reference:
            # A reused archive directory must not make an old window look like
            # part of this recording when this run requested no window.
            try:
                (output_dir / f"{name}.window.jsonl").unlink()
            except FileNotFoundError:
                pass

    archive = ReferenceTraceArchive(output_dir, name) if record_reference else None
    # Side files that only exist when the guest uses paging or the x87.
    fpu_log = _LazyFile(output_dir / f"{name}.fpu")
    exception_log = _LazyFile(output_dir / f"{name}.exc")
    for side in (fpu_log, exception_log):
        side.remove_stale()

    mapped_size = 0x1000000 if drive else 0x110000
    cpu = DualEngine(mapped_size)
    cpu.mem_write(0xf0000, rom)
    if vga:
        cpu.mem_write(0xc0000, vga)
    cpu.reg_write(x.UC_X86_REG_CS, 0xf000)
    cpu.reg_write(x.UC_X86_REG_CR0, 0x60000010)  # P5 reset, Intel 241428-003 table 4-2
    cpu.reg_write(x.UC_X86_REG_DX, 0x517)
    # The port model supplies a deterministic RTC and an empty keyboard
    # until a controller or keyboard command queues its response.
    events = []
    pending = []
    cmos = 0
    rtc_control = {0x0a: 0, 0x0b: 0}

    vga_status = [0]
    # What a display needs besides memory; the RTL bench starts from it.
    video = {"seq_index": 0, "crtc_index": 0, "map": 0xf, "mode": 0xe, "start": 0,
             "dac_write": 0, "dac_phase": 0, "dac": [0] * 768}

    def video_port(port, value, size):
        for i in range(size):
            byte = value >> (8 * i) & 0xff
            at = port + i
            if at == 0x3c4:
                video["seq_index"] = byte
            elif at == 0x3c5 and video["seq_index"] == 2:
                video["map"] = byte
            elif at == 0x3c5 and video["seq_index"] == 4:
                video["mode"] = byte
            elif at == 0x3c8:
                video.update(dac_write=byte, dac_phase=0)
            elif at == 0x3c9:
                video["dac"][video["dac_write"] * 3 + video["dac_phase"]] = byte & 63
                video["dac_phase"] += 1
                if video["dac_phase"] == 3:
                    video.update(dac_write=video["dac_write"] + 1 & 0xff, dac_phase=0)
            elif at == 0x3d4:
                video["crtc_index"] = byte
            elif at == 0x3d5 and video["crtc_index"] == 0x0c:
                video["start"] = video["start"] & 0xff | byte << 8
            elif at == 0x3d5 and video["crtc_index"] == 0x0d:
                video["start"] = video["start"] & 0xff00 | byte

    ff = {"running": False, "seen": 0, "vector": None, "undo": None}

    def ff_sync():
        """Take the instructions run since the last call off the PIT period."""
        timer_state["countdown"] -= counter.count - ff["seen"]
        ff["seen"] = counter.count

    def ff_port_denied(uc):
        """Leave a port access that needs the TSS bitmap to the exact path."""
        if not uc.reg_read(x.UC_X86_REG_CR0) & 1:
            return False
        flags = uc.reg_read(x.UC_X86_REG_EFLAGS)
        if not flags & 0x20000 and uc.reg_read(x.UC_X86_REG_CS) & 3 <= flags >> 12 & 3:
            return False
        ff["undo"] = [(reg, uc.reg_read(reg)) for reg in (
            x.UC_X86_REG_EIP, x.UC_X86_REG_EAX, x.UC_X86_REG_ECX, x.UC_X86_REG_ESI, x.UC_X86_REG_EDI)]
        uc.emu_stop()
        return True

    def port_in(uc, port, size, user):
        if ff["running"] and ff_port_denied(uc):
            return 0
        if ff["running"]:
            events.clear()
            if 0x20 <= port <= 0x43:
                ff_sync()
        if drive and (0x1f0 <= port <= 0x1f7 or port == 0x3f6):
            value = drive.read(port)
        elif port == 0xcfc:
            value = (1 << (8*size)) - 1
        elif timer and port == 0x20:
            # Master 8259A IRR or ISR, bit 0 only (IRQ0).
            value = int(pic["in_service"]) if pic["read_isr"] else int(timer_state["pending"])
        elif timer and port == 0x21:
            value = pic["mask"]
        elif timer and port == 0x40:
            if pit["latch"]:
                value = pit["latch"].pop(0)
            else:
                live = pit_count_bytes()
                value = live[pit["toggle"] % len(live)]
                pit["toggle"] ^= 1 if len(live) == 2 else 0
        elif timer and port == 0x3da:
            # ASSUMPTION: input status 1 alternates retrace and display on
            # every read, so retrace waits finish deterministically.
            vga_status[0] ^= 0x09
            value = vga_status[0]
        elif port == 0x64:
            value = int(bool(pending))
        elif port == 0x60:
            value = pending.pop(0)
        elif port == 0x71:
            # Fixed time and date, with writable RTC control registers.
            value = {15: response, 4: 0x12, 2: 0x34, 0: 0x56}.get(cmos, 0)
            value = rtc_control.get(cmos, value)
            if drive:
                # 15 MiB above 1 MiB, reported in KiB at 17h and 30h.
                value = {0x18: 0x3c, 0x31: 0x3c, 0x3d: 2, 0x3f: 1, 0x32: 0x19, 9: 0x94, 8: 0x12, 7: 0x31}.get(cmos, value)
        else:
            value = 0
        events.append((1, port, value, size))
        return value

    # Optional timer. ASSUMPTION: 8 retirements per 1.193182 MHz PIT clock,
    # about 9.5 million instructions per second. IRQ0 follows the 8259A
    # vector base, mask and in-service bit programmed by the guest.
    pic = {"base": 8, "mask": 0xff, "step": 0, "icw1": 0, "in_service": False, "read_isr": False}
    pit = {"divisor": 65536, "access": 0, "low": None, "mode": 3, "latch": [], "toggle": 0}
    timer_state = {"countdown": 65536 * 8, "pending": False}
    irq_rows = []

    def pit_count():
        """Channel 0 count element, from the same 8-retirement PIT clock.

        `countdown` retirements remain before the next IRQ0, so
        ceil(countdown / 8) input clocks remain in the period. Mode 2
        decrements by one per clock. Mode 3 with an even count decrements by
        two and reloads at half period (8254 data sheet, mode 3). ASSUMPTION:
        odd mode 3 counts use the same even-count sequence.
        """
        clocks = max(0, (timer_state["countdown"] + 7) // 8)
        divisor = pit["divisor"]
        if pit["mode"] & 3 == 3:
            half = max(1, divisor // 2)
            count = divisor - 2 * ((divisor - clocks) % half)
        else:
            count = clocks
        return count & 0xffff

    def pit_count_bytes():
        count = pit_count()
        return {1: [count & 0xff], 2: [count >> 8]}.get(
            pit["access"], [count & 0xff, count >> 8])

    def timer_port(port, value):
        if port == 0x20:
            if value & 0x10:
                pic.update(step=1, icw1=value)
            elif (value & 0xe0) in (0x20, 0x60) and not value & 0x18:
                pic["in_service"] = False      # nonspecific or specific EOI
            elif value & 0x18 == 0x08 and value & 2:
                pic["read_isr"] = bool(value & 1)   # OCW3 register select
        elif port == 0x21:
            if pic["step"] == 1:
                pic["base"] = value & 0xf8
                pic["step"] = 2 if not pic["icw1"] & 2 else (3 if pic["icw1"] & 1 else 0)
            elif pic["step"] == 2:
                pic["step"] = 3 if pic["icw1"] & 1 else 0
            elif pic["step"] == 3:
                pic["step"] = 0
            else:
                pic["mask"] = value
        elif port == 0x43 and value >> 6 == 0 and not value & 0x30:
            # Counter latch command (Intel 8254 data sheet 231164,
            # "Counter Latch Command"): a second latch before the first is
            # read is ignored.
            if not pit["latch"]:
                pit["latch"] = pit_count_bytes()
        elif port == 0x43 and value >> 6 == 0:
            pit["access"] = (value >> 4) & 3
            pit["low"] = None
            pit["mode"] = (value >> 1) & 7
            pit["latch"] = []
            pit["toggle"] = 0
        elif port == 0x40:
            if pit["access"] == 3 and pit["low"] is None:
                pit["low"] = value & 0xff
                return
            divisor = value & 0xff if pit["access"] != 3 else pit["low"] | (value & 0xff) << 8
            if pit["access"] == 2:
                divisor = (value & 0xff) << 8
            pit["divisor"] = divisor or 65536
            pit["low"] = None
            timer_state["countdown"] = pit["divisor"] * 8

    def port_out(uc, port, size, value, user):
        nonlocal cmos
        if ff["running"] and ff_port_denied(uc):
            return
        if ff["running"]:
            events.clear()
            if 0x20 <= port <= 0x43:
                ff_sync()
        if 0x3c0 <= port <= 0x3df:
            video_port(port, value, size)
        if timer and port in (0x20, 0x21, 0x40, 0x43):
            timer_port(port, value)
        if drive and (0x1f0 <= port <= 0x1f7 or port == 0x3f6):
            drive.write(port, value)
        if port == 0x70:
            cmos = value & 127
        elif port == 0x71 and cmos in rtc_control:
            rtc_control[cmos] = value & (0x7f if cmos == 0x0a else 0xff)
        if port in (0x60, 0x64):
            pending.extend({
                (0x64, 0xaa): [0x55], (0x64, 0xab): [0],
                (0x60, 0xff): [0xfa, 0xaa], (0x60, 0xf5): [0xfa],
                (0x60, 0xf4): [0xfa],
            }.get((port, value), []))
        if stats is not None:
            stats.port_write(current_instruction_index, port, value, None)
        events.append((2, port, value, size))
        if ff["running"] and port in (0x20, 0x21, 0x40):
            counter.limit = counter.count       # the next tick may be earlier

    cpu.hook_add(UC_HOOK_INSN, port_in, None, 1, 0, x.UC_X86_INS_IN)
    transactions = [] if not record_reference else None
    current_accesses = []
    current_instruction_index = 0
    capture_current_instruction = True
    total_accesses = 0
    x87_overrides = 0       # libm results replaced by correctly rounded ones
    interrupt_target_base = None
    memory_recording = True

    def memory(uc, access, address, size, value, user):
        nonlocal total_accesses
        if not memory_recording:
            return
        write = access == UC_MEM_WRITE
        # Unicorn 2.1.4 reports the physical address of the first byte, also
        # with paging on, and only after the first page translated; the
        # archive keeps that address (tb/README_paging_reference.md).
        crossing = cpu.paging and (address & 0xfff) + size > 0x1000
        if crossing:
            # The second page's frame is unknown here. A read's value comes
            # from the READ_AFTER hook; a #PF on the second page drops it.
            pending_crossing[0] = (current_accesses, len(current_accesses), write,
                                   not explore or capture_current_instruction)
            if not write:
                value = None
        elif not write:
            value = int.from_bytes(uc.mem_read(address, size), "little")
        if write:
            # Measured: QEMU's 16-bit store of a wider helper value (FNSTENV
            # FIP) reports the unmasked value, and 8-byte stores report a
            # signed value; only `size` bytes are written.
            value &= (1 << (8 * size)) - 1
        total_accesses += 1
        if not explore or capture_current_instruction:
            current_accesses.append((current_instruction_index, int(write),
                                     address, size, value))

    pending_crossing = [None]

    def memory_read_after(uc, access, address, size, value, user):
        """Complete a page-crossing read with the value Unicorn loaded."""
        entry = pending_crossing[0]
        if entry is None or entry[2]:
            return
        pending_crossing[0] = None
        accesses, slot, _, captured = entry
        if captured and slot < len(accesses) and accesses[slot][2] == address and accesses[slot][4] is None:
            accesses[slot] = accesses[slot][:4] + (value & ((1 << (8 * size)) - 1),)

    def drop_faulting_crossing(cr2):
        """Remove a page-crossing access whose second page raised #PF.

        QEMU checks both pages before it moves any byte, so the access never
        happens. CR2 is then the page-aligned linear address of the second
        page.
        """
        nonlocal total_accesses
        entry = pending_crossing[0]
        pending_crossing[0] = None
        if entry is None or cr2 & 0xfff:
            return
        accesses, slot, write, captured = entry
        if accesses is not current_accesses:
            return
        if not captured:
            if slot == len(accesses):
                total_accesses -= 1
            return
        if slot == len(accesses) - 1 and (write or accesses[slot][4] is None):
            accesses.pop()
            total_accesses -= 1
        else:
            raise UnsupportedReferenceOperation("#PF after a page-crossing access is ambiguous")

    def interrupt_kind(vector):
        """'irq' (delivered by the loop), 'int' (INT n/INT3/INTO) or 'exception'."""
        if delivering_irq:
            return "irq"
        try:
            code = cpu.linear_read(pc, 6)
        except (UcError, LinearAddressFault):
            return "exception"
        offset = 0
        while offset < 5 and code[offset] in _PREFIXES:
            offset += 1
        opcode = code[offset]
        if ((opcode == 0xcd and code[offset + 1] == vector) or (opcode == 0xcc and vector == 3)
                or (opcode == 0xce and vector == 4)):
            return "int"
        return "exception"

    def check_exception(vector, error_code):
        """Cross-check QEMU's #PF error code against the oracle's own walk."""
        if vector != 14:
            return
        cr2 = cpu.fast_read(x.UC_X86_REG_CR2)
        present = cpu.translate(cr2) is not None
        user_mode = (cpu.fast_read(x.UC_X86_REG_CS) & 3) == 3
        if bool(error_code & 1) != present or bool(error_code & 4) != user_mode:
            raise UnsupportedReferenceOperation(
                f"#PF error code {error_code:x} disagrees with the page walk of CR2 {cr2:08x}")

    def interrupt(uc, vector, user):
        nonlocal interrupt_target_base, memory_recording, total_accesses
        if ff["running"]:
            ff["vector"] = vector
            uc.emu_stop()
            return
        if stats is not None:
            cr0 = uc.reg_read(x.UC_X86_REG_CR0)
            vm86 = bool(uc.reg_read(x.UC_X86_REG_EFLAGS) & 0x20000)
            stats.interrupt(current_instruction_index, vector, interrupt_kind(vector),
                            "vm86" if vm86 else ("prot" if cr0 & 1 else "real"),
                            uc.reg_read(x.UC_X86_REG_AX), uc.reg_read(x.UC_X86_REG_CS) & 3)
            if not cr0 & 1 and vector == 0x21 and uc.reg_read(x.UC_X86_REG_AX) >> 8 == 0x4b:
                address = (uc.reg_read(x.UC_X86_REG_DS) << 4) + uc.reg_read(x.UC_X86_REG_DX)
                path = bytes(uc.mem_read(address, 80)).split(b"\0")[0].decode("latin-1")
                stats.execs.append((current_instruction_index, path))
        if uc.reg_read(x.UC_X86_REG_CR0) & 1:
            # Unicorn delegates protected INT and exception entry to the caller.
            kind = "exception" if forced_exception is not None else interrupt_kind(vector)
            if (kind == "exception" and forced_exception is None and vector == 14 and
                    (uc.reg_read(x.UC_X86_REG_EIP) & (0xffffffff if code32 else 0xffff)) != start_ip):
                # Measured: Unicorn translates the next instruction inside the
                # same single-step, so a #PF on fetching it reaches this hook
                # with EIP already past the current instruction. That fault
                # belongs to the next instruction: record it and enter the
                # handler before the next row, as an external interrupt is.
                pending_fetch_fault.append((vector, context_error_code(bytes(uc.context_save())),
                                            uc.reg_read(x.UC_X86_REG_CR2)))
                end_exception_delivery(uc)
                uc.emu_stop()
                return
            if forced_exception is not None:
                vector = forced_exception[0]
            if kind == "exception" and vector == 14:
                drop_faulting_crossing(uc.reg_read(x.UC_X86_REG_CR2))
            memory_recording = False
            before = len(current_accesses)
            try:
                error_code = None
                if kind == "exception" and forced_exception is not None:
                    error_code = forced_exception[1]
                    uc.reg_write(x.UC_X86_REG_CR2, forced_exception[2])
                    exception_log.write(
                        f"{current_instruction_index:x} {vector:x} {error_code:x} "
                        f"{forced_exception[2]:x}\n")
                elif kind == "exception":
                    blob = bytes(uc.context_save())
                    error_code = context_error_code(blob)
                    check_exception(vector, error_code)
                    exception_log.write(
                        f"{current_instruction_index:x} {vector:x} {error_code:x} "
                        f"{uc.reg_read(x.UC_X86_REG_CR2):x}\n")
                int_length = 2
                if kind == "int":
                    code = cpu.linear_read(pc, 6)
                    offset = 0
                    while offset < 5 and code[offset] in _PREFIXES:
                        offset += 1
                    int_length = offset + (2 if code[offset] == 0xcd else 1)
                interrupt_target_base = protected_interrupt_entry(
                    uc, vector, current_accesses, current_instruction_index,
                    kind=kind, error_code=error_code, int_length=int_length)
            finally:
                # protected_interrupt_entry uses Unicorn API memory access,
                # which bypasses the normal memory hook by design.
                total_accesses += len(current_accesses) - before
                memory_recording = True
            return
        # Unicorn delegates INT entry. Intel 241430-004 ch. 25,
        # INT/INTO REAL-ADDRESS-MODE PROC. API memory calls bypass hooks.
        sp = uc.reg_read(x.UC_X86_REG_SP)
        base = uc.reg_read(x.UC_X86_REG_SS) << 4
        flags = uc.reg_read(x.UC_X86_REG_EFLAGS)
        for word in (flags & 0xffff, uc.reg_read(x.UC_X86_REG_CS), uc.reg_read(x.UC_X86_REG_IP)):
            sp = (sp - 2) & 0xffff
            uc.mem_write(base+sp, word.to_bytes(2, "little"))
            current_accesses.append((current_instruction_index, 1, base+sp, 2, word))
            total_accesses += 1
        uc.reg_write(x.UC_X86_REG_SP, sp)
        uc.reg_write(x.UC_X86_REG_EFLAGS, flags & ~0x40300)
        entry = uc.reg_read(x.UC_X86_REG_IDTR)[1] + vector * 4   # the IVT follows IDTR in real mode too
        for reg in (x.UC_X86_REG_IP, x.UC_X86_REG_CS):
            word = int.from_bytes(uc.mem_read(entry, 2), "little")
            current_accesses.append((current_instruction_index, 0, entry, 2, word))
            total_accesses += 1
            uc.reg_write(reg, word)
            entry += 2

    cpu.hook_add(UC_HOOK_INTR, interrupt)
    if fast_forward:
        counter = _install_counter(cpu, output_dir)

        def cpuid(uc, user):
            leaf = uc.reg_read(x.UC_X86_REG_EAX)
            for reg, value in zip((x.UC_X86_REG_EAX, x.UC_X86_REG_EBX, x.UC_X86_REG_ECX, x.UC_X86_REG_EDX),
                                  CPUID_LEAVES.get(leaf, CPUID_LEAVES[1])):
                uc.reg_write(reg, value)
            return 1
        cpu.hook_add(UC_HOOK_INSN, cpuid, None, 1, 0, x.UC_X86_INS_CPUID)
    else:
        cpu.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, memory)
        cpu.hook_read_after(memory_read_after)
    cpu.hook_add(UC_HOOK_INSN, port_out, None, 1, 0, x.UC_X86_INS_OUT)
    pc = 0xffff0  # Unicorn real mode lacks the hidden high reset CS base.
    read = cpu.fast_read
    rows = [] if not explore and not record_reference else None
    pending_accesses = []
    mask = 0xffff
    entries = 0
    bio_entries = 0
    protected_base = None
    stop_reason = None
    failure = None
    retired_instructions = 0
    failed_pc = None
    failed_instruction_accesses = 0
    previous_opcode_bytes = b""
    halt_waiting = False
    pending_fetch_fault = []
    forced_exception = None
    start_ip = 0
    code32 = False
    delivering_irq = False
    start_index = 0

    def checkpoint_state(index):
        """Oracle-side state at the top of retirement `index`."""
        return {
            "format": CHECKPOINT_FORMAT, "index": index, "pc": pc,
            "code32": cpu.code32, "protected_base": protected_base,
            "mask": mask, "entries": entries, "bio_entries": bio_entries,
            "total_accesses": total_accesses,
            "previous_opcode_bytes": previous_opcode_bytes.hex(),
            "halt_waiting": halt_waiting,
            "pending_accesses": [list(item) for item in pending_accesses],
            "keyboard": list(pending), "cmos": cmos,
            "rtc_control": {str(k): v for k, v in rtc_control.items()},
            "vga_status": vga_status[0], "video": dict(video), "pic": dict(pic), "pit": dict(pit),
            "timer_state": dict(timer_state), "timer": timer,
            "irq_rows": [list(item) for item in irq_rows],
            "drive": None if drive is None else {
                "reg": list(drive.reg), "data": drive.data.hex(), "busy": drive.busy,
                "image_sha256": hashlib.sha256(drive.image).hexdigest()},
            "registers": checkpoint_registers(cpu),
            "stats": None if stats is None else stats.state(),
        }

    if resume is not None:
        resume = Path(resume)
        state = json.loads((resume / "checkpoint.json").read_text())
        if state["format"] != CHECKPOINT_FORMAT:
            raise ValueError(f"checkpoint format {state['format']} is not {CHECKPOINT_FORMAT}")
        if state["timer"] != timer:
            raise ValueError("checkpoint and run disagree on --timer")
        if drive is not None and state["drive"]["image_sha256"] != hashlib.sha256(drive.image).hexdigest():
            raise ValueError("checkpoint was taken with a different disk image")
        image = (resume / "memory.bin").read_bytes()
        if len(image) != mapped_size:
            raise ValueError("checkpoint memory size differs from this run")
        cpu.mem_write(0, image)
        cpu.restore_context_bytes((resume / "context.bin").read_bytes(), state["code32"])
        start_index = state["index"]
        pc = state["pc"]
        protected_base = state["protected_base"]
        mask = state["mask"]
        entries, bio_entries = state["entries"], state["bio_entries"]
        total_accesses = state["total_accesses"]
        previous_opcode_bytes = bytes.fromhex(state["previous_opcode_bytes"])
        if stats is not None and state.get("stats"):
            stats.load(state["stats"])
        halt_waiting = state["halt_waiting"]
        pending_accesses = [tuple(item) for item in state["pending_accesses"]]
        pending[:] = state["keyboard"]
        cmos = state["cmos"]
        rtc_control.update({int(k): v for k, v in state["rtc_control"].items()})
        vga_status[0] = state["vga_status"]
        video.update(state.get("video", {}))
        pic.update(state["pic"])
        pit.update(state["pit"])
        timer_state.update(state["timer_state"])
        irq_rows[:] = [tuple(item) for item in state["irq_rows"]]
        if drive is not None:
            drive.reg[:] = state["drive"]["reg"]
            drive.data = bytes.fromhex(state["drive"]["data"])
            drive.busy = state["drive"]["busy"]
        if instruction_budget <= start_index:
            raise ValueError("instruction_budget must exceed the checkpoint index")

        if not explore:
            write_start(output_dir, name, state, image)

    def save_checkpoint(index, directory):
        directory = Path(directory)
        directory.mkdir(parents=True, exist_ok=True)
        (directory / "memory.bin").write_bytes(cpu.mem_read(0, mapped_size))
        (directory / "context.bin").write_bytes(bytes(cpu.active.context_save()))
        (directory / "checkpoint.json").write_text(
            json.dumps(checkpoint_state(index), indent=1, sort_keys=True) + "\n")

    def io_permission_denied():
        """QEMU check_io for IN/OUT/INS/OUTS at CPL > IOPL or in VM86 mode.

        Measured: Unicorn 2.1.4 performs no I/O permission check, so the
        oracle applies the rule itself (Intel 241430-004 ch. 15; QEMU
        target/i386/seg_helper.c check_io): a present 32-bit TSS (type 9 as
        loaded) with limit >= 103, the bitmap offset word at TSS+66h, and
        the bitmap word holding the port's bits within the limit; any set
        bit for the accessed bytes denies the access. Both bitmap reads are
        logged as word transfers of the current row.
        """
        nonlocal total_accesses
        flags = read(x.UC_X86_REG_EFLAGS)
        vm86 = bool(flags & 0x20000)
        cpl = 3 if vm86 else read(x.UC_X86_REG_CS) & 3
        if not (read(x.UC_X86_REG_CR0) & 1) or (cpl <= (flags >> 12) & 3 and not vm86):
            return False
        code = cpu.peek(pc, 6)
        offset = 0
        opsize = 4 if code32 else 2
        while offset < 5 and code[offset] in _PREFIXES:
            if code[offset] == 0x66:
                opsize = 6 - opsize
            offset += 1
        opcode = code[offset]
        if opcode in (0xe4, 0xe5, 0xe6, 0xe7):
            port = code[offset + 1]
        elif opcode in (0xec, 0xed, 0xee, 0xef, 0x6c, 0x6d, 0x6e, 0x6f):
            port = read(x.UC_X86_REG_DX)
        else:
            return False
        size = 1 if opcode % 2 == 0 else opsize
        tr = context_segment_caches(bytes(cpu.active.context_save()))["tr"]
        memory = _GuestMemory(cpu.active)
        if not tr["flags"] & 0x8000 or (tr["flags"] >> 8) & 0xf != 9 or tr["limit"] < 103:
            return True
        address, data = memory.read(tr["base"] + 0x66, 2)
        base = int.from_bytes(data, "little")
        current_accesses.append((current_instruction_index, 0, address, 2, base))
        total_accesses += 1
        where = base + (port >> 3)
        if where + 1 > tr["limit"]:
            return True
        address, data = memory.read(tr["base"] + where, 2)
        bits = int.from_bytes(data, "little")
        current_accesses.append((current_instruction_index, 0, address, 2, bits))
        total_accesses += 1
        return bool((bits >> (port & 7)) & ((1 << size) - 1))

    def deliver_fetch_fault(index):
        """Enter the deferred instruction-fetch #PF before row `index`."""
        nonlocal forced_exception, current_accesses, pending_accesses, current_instruction_index
        nonlocal capture_current_instruction, protected_base
        current_accesses = pending_accesses
        current_instruction_index = index
        capture_current_instruction = not explore or (
            trace_window is not None and window_start <= index < window_end)
        forced_exception = pending_fetch_fault.pop()
        try:
            interrupt(cpu, forced_exception[0], None)
        finally:
            forced_exception = None
        protected_base, target32 = interrupt_target_base
        cpu.select(target32)
        return protected_base + (read(x.UC_X86_REG_EIP) if target32 else read(x.UC_X86_REG_IP))

    def deliver(vector, index):
        """Enter an interrupt before row `index`, which owns the accesses."""
        nonlocal current_accesses, pending_accesses, current_instruction_index
        nonlocal capture_current_instruction, protected_base
        nonlocal delivering_irq
        current_accesses = pending_accesses
        current_instruction_index = index
        capture_current_instruction = not explore or (
            trace_window is not None and window_start <= index < window_end)
        delivering_irq = True
        try:
            interrupt(cpu, vector, None)
        finally:
            delivering_irq = False
        if read(x.UC_X86_REG_CR0) & 1:
            protected_base, target32 = interrupt_target_base
            cpu.select(target32)
            return protected_base + (read(x.UC_X86_REG_EIP) if target32 else read(x.UC_X86_REG_IP))
        protected_base = None
        cpu.select(False)
        return (read(x.UC_X86_REG_CS) << 4) + read(x.UC_X86_REG_IP)

    save_states = set(save_states)
    if (save_states or save_state_every) and state_dir is None:
        raise ValueError("saving checkpoints requires state_dir")
    next_progress = start_index + progress if progress else None

    def fast_chunk(n):
        """Run natively from retirement n; returns the new index.

        Stops at the next tick, save point or budget, before an instruction
        that raises an interrupt or exception, and after HLT.
        """
        nonlocal pc, protected_base, previous_opcode_bytes, halt_waiting
        room = instruction_budget - 1 - n
        if save_state_every:
            room = min(room, save_state_every - n % save_state_every)
        for point in save_states:
            if point > n:
                room = min(room, point - n)
        # A tick waiting for IF or the 8259A is offered again soon.
        room = min(room, 256 if timer_state["pending"] else max(1, timer_state["countdown"] - 1))
        end_exception_delivery(cpu.active)
        base = (read(x.UC_X86_REG_CS) << 4) if protected_base is None else protected_base
        begin = pc - base if cpu.code32 else pc - base + (read(x.UC_X86_REG_CS) << 4)
        first = counter.count
        ff.update(running=True, seen=first, vector=None, undo=None)
        counter.limit = first + room
        try:
            cpu.emu_start(begin & 0xffffffff, 0)
        except UcError:
            # The exact path repeats the instruction and reports the reason.
            pass
        finally:
            ff["running"] = False
        ff_sync()
        ran = counter.count - first
        if ff["undo"]:
            for reg, value in ff["undo"]:
                cpu.active.reg_write(reg, value)
        stopped = counter.count >= counter.limit
        counter.limit = (1 << 64) - 1
        real = not read(x.UC_X86_REG_CR0) & 1
        cache = context_segment_caches(bytes(cpu.active.context_save()))["cs"]
        next32 = not real and bool(cache["flags"] & 0x400000)
        protected_base = None if real else cache["base"]
        at = read(x.UC_X86_REG_EIP) & (0xffffffff if next32 else 0xffff)
        cpu.refresh_paging()
        if ff["vector"] is not None:
            end_exception_delivery(cpu.active)      # it will be raised again
            # INT n, INT3 and INTO arrive with EIP behind them; execute them on the exact path.
            code = cpu.peek(cache["base"] + (at - 2 & 0xffffffff), 2)
            if code == bytes((0xcd, ff["vector"])):
                at -= 2
            elif (ff["vector"], code[1]) in ((3, 0xcc), (4, 0xce)):
                at -= 1
            ran = max(0, ran - 1)
        elif ff["undo"]:
            ran = max(0, ran - 1)
        elif not stopped and cpu.peek(cache["base"] + at - 1, 1) == b"\xf4":
            if stop is not None and stop == cache["base"] + at - 1:
                at -= 1                     # the requested stop is this HLT
            else:
                timer_state["countdown"] = 1
                halt_waiting = True
        pc = cache["base"] + at & 0xffffffff
        previous_opcode_bytes = b""
        cpu.select(next32)
        return n + ran

    n = start_index - 1
    while n + 1 < instruction_budget:
        n += 1
        if fast_forward and not halt_waiting and not pending_fetch_fault and n + 1 < instruction_budget:
            n = fast_chunk(n)
        if (n in save_states or (save_state_every and n and n % save_state_every == 0)) and (
                resume is None or n != start_index):
            save_checkpoint(n, Path(state_dir) / f"state-{n}")
        if next_progress is not None and n >= next_progress:
            next_progress += progress
            print(f"progress {n} pc={pc:08x} cs={read(x.UC_X86_REG_CS):04x} "
                  f"cr0={read(x.UC_X86_REG_CR0):08x} code32={int(cpu.code32)}"
                  + ("" if stats is None else " " + stats.brief()),
                  file=sys.stderr, flush=True)
        if timer and n:
            timer_state["countdown"] -= 1
            if timer_state["countdown"] <= 0:
                timer_state["countdown"] += pit["divisor"] * 8
                timer_state["pending"] = True
            # STI, MOV SS and POP SS delay recognition by one instruction.
            shadow = previous_opcode_bytes[:1] in (b"\xfb", b"\x17") or (
                previous_opcode_bytes[:1] == b"\x8e" and (previous_opcode_bytes[1] >> 3) & 7 == 2)
            if (timer_state["pending"] and not pic["in_service"] and not pic["mask"] & 1 and
                    read(x.UC_X86_REG_EFLAGS) & 0x200 and not shadow):
                timer_state["pending"] = False
                pic["in_service"] = True
                irq_rows.append((n, pic["base"]))
                interrupt_target_base = None
                halt_waiting = False
                try:
                    pc = deliver(pic["base"], n)
                except (ProtectedInterruptFault, UnsupportedReferenceOperation, UcError) as exc:
                    if not (explore or record_reference):
                        raise
                    stop_reason = "unsupported_reference_operation"
                    failure = exc
                    failed_pc = pc
                    retired_instructions = n
                    break
        if pending_fetch_fault:
            interrupt_target_base = None
            try:
                pc = deliver_fetch_fault(n)
            except (ProtectedInterruptFault, UnsupportedReferenceOperation, UcError) as exc:
                if not (explore or record_reference):
                    raise
                stop_reason = "unsupported_reference_operation"
                failure = exc
                failed_pc = pc
                retired_instructions = n
                break
        if halt_waiting:
            # A halted processor waits for an interrupt the timer cannot deliver.
            stop_reason = "unsupported_reference_operation"
            failure = UnsupportedReferenceOperation("HLT with IRQ0 masked or in service")
            failed_pc = pc
            retired_instructions = n
            break
        if (stop is not None and pc == stop) or (stop_code32 and cpu.code32):
            stop_reason = "checkpoint_reached"
            retired_instructions = n
            break
        # The boot checks below name real-mode addresses only.
        if drive and protected_base is None and pc == 0x7c00:
            lba = (0, 17)[entries]
            assert cpu.linear_read(pc, 512) == drive.image[lba*512:(lba+1)*512]
            entries += 1
        if drive and protected_base is None and pc == 0x61d:
            assert cpu.mem_read(0x600, 512) == drive.image[:512]
        if drive and protected_base is None and pc == 0x700:
            if bio_entries == 0:
                assert cpu.mem_read(0x500, 512) == drive.image[100*512:101*512]
                assert cpu.mem_read(0x700, 44*512) == drive.image[132*512:176*512]
            else:
                assert cpu.mem_read(0x700, 44*512-0x1ef) == drive.image[132*512+0x1ef:176*512]
            bio_entries += 1
        try:
            opcode = cpu.peek(pc, 1)[0]
        except UcError as exc:
            if not (explore or record_reference):
                raise
            stop_reason = "unsupported_reference_operation"
            failure = exc
            failed_pc = pc
            retired_instructions = n
            failed_instruction_accesses = 0
            break
        # In UC_MODE_16 emu_start derives IP by subtracting CS << 4,
        # even after a protected-mode jump has loaded a descriptor base.
        start_cs = read(x.UC_X86_REG_CS)
        cs_bias = start_cs << 4
        code32 = cpu.code32
        if code32:
            # UC_MODE_32 takes the code-segment offset directly.
            cs_bias = 0
            start_ip = (pc - protected_base) & 0xffffffff
        else:
            start_ip = (pc - (cs_bias if protected_base is None else protected_base)) & 0xffff
        pre_eax = read(x.UC_X86_REG_EAX) if opcode == 0x0f else 0
        x87 = _x87_escape(cpu, pc) if (0xd8 <= opcode <= 0xdf or opcode == 0x9b or
                                         opcode in _PREFIXES) else None
        x87_pre = None
        if (x87 is not None and x87[0] == 0xd9 and x87[1] in x87_model.TRANSCENDENTAL and
                not read(x.UC_X86_REG_CR0) & 0xc):
            x87_pre = _x87_state(cpu)
        start_cl = read(x.UC_X86_REG_CL) if opcode == 0xd3 else 0
        events.clear()
        instruction_access_total_before = total_accesses
        current_instruction_index = n
        capture_current_instruction = not explore or (
            trace_window is not None and window_start <= n < window_end)
        current_accesses = pending_accesses
        instruction_access_start = len(current_accesses)
        pending_accesses = []
        pending_crossing[0] = None
        in_window = trace_window is not None and window_start <= n < window_end
        before_registers = _register_snapshot(cpu) if in_window else None
        instruction_bytes = None

        def code_bytes(uc, address, size, user):
            nonlocal instruction_bytes
            # Invalid x86 opcodes can report a sentinel size in Unicorn.
            # Let emu_start report the fault without allocating that buffer.
            if instruction_bytes is None and 1 <= size <= 15:
                instruction_bytes = bytes(cpu.peek(address, size))

        interrupt_target_base = None
        # Unicorn single-steps REP iterations. Group them into one retirement.
        if in_window:
            # A prior repeated-PC visit may already be translated. Invalidate
            # this small code region so Unicorn attaches the newly requested
            # code hook to that translation.
            # Unicorn translates these linear addresses itself.
            memory_end = 0x1000000 if drive else 0x110000
            cpu.ctl_remove_cache(pc, pc + 15 if cpu.paging else min(pc + 15, memory_end - 1))
        code_hook = cpu.hook_add(UC_HOOK_CODE, code_bytes) if in_window else None
        # REP may follow other prefixes, as in 67 F3 66 A5.
        lead = cpu.peek(pc, 4)
        repeated = False
        for byte in lead:
            if byte in (0xf2, 0xf3):
                repeated = True
            elif byte not in (0x26, 0x2e, 0x36, 0x3e, 0x64, 0x65, 0x66, 0x67, 0xf0):
                break
        # JMP, CALL or IRET may switch tasks (Intel 241430-004 ch. 13).
        task_before = None
        if protected_base is not None:
            body = cpu.peek(pc, 6)
            offset = 0
            while offset < 5 and body[offset] in _PREFIXES:
                offset += 1
            if body[offset] in (0xea, 0x9a, 0xcf) or (
                    body[offset] == 0xff and (body[offset + 1] >> 3) & 7 in (3, 5)):
                task_before = cpu.reg_read(x.UC_X86_REG_TR)[0]
        try:
            try:
                # A 32-bit REP count can exceed 64 Ki iterations (Quake's
                # memset of its 8 MiB hunk); the bound only stops a REP
                # that never ends.
                bound = max(65537, read(x.UC_X86_REG_ECX) + 2) if repeated else 1
                for _ in range(bound):
                    if protected_base is not None and io_permission_denied():
                        # #GP(0) on the I/O instruction; it does not execute.
                        forced_exception = (13, 0, read(x.UC_X86_REG_CR2))
                        try:
                            interrupt(cpu.active, 13, None)
                        finally:
                            forced_exception = None
                        break
                    if protected_base is None and opcode in (0xca, 0xcb, 0xcf):
                        stack = (read(x.UC_X86_REG_SS) << 4) + read(x.UC_X86_REG_SP)
                        return_ip = int.from_bytes(cpu.mem_read(stack, 2), "little")
                    if fast_forward:
                        # A counted run after an uncounted one makes Unicorn
                        # drop all translated code; use the native counter.
                        counter.limit = counter.count + 1
                        cpu.emu_start(cs_bias + start_ip, 0)
                    else:
                        cpu.emu_start(cs_bias + start_ip, 0, count=1)
                    # Interrupt entry reads the current SS from Unicorn's
                    # hidden segment cache, so no MOV SS snapshot is kept.
                    if protected_base is None and opcode in (0xca, 0xcb, 0xcf):
                        # Unicorn 2.1.4 can leave IP at RETF after popping both
                        # words. Intel 241430-004 RET/IRET specifies the saved IP.
                        observed = read(x.UC_X86_REG_IP)
                        if observed != return_ip:
                            assert observed == start_ip
                            cpu.reg_write(x.UC_X86_REG_IP, return_ip)
                    if not repeated or read(
                            x.UC_X86_REG_EIP if code32 else x.UC_X86_REG_IP) != start_ip:
                        break
                else:
                    raise UnsupportedReferenceOperation(
                        f"REP iteration bound of {bound} was exhausted")
            except (ProtectedInterruptFault, UnsupportedReferenceOperation,
                    UcError) as exc:
                if not (explore or record_reference):
                    raise
                stop_reason = "unsupported_reference_operation"
                failure = exc
                failed_pc = pc
                retired_instructions = n
                failed_instruction_accesses = (
                    len(current_accesses) - instruction_access_start)
            finally:
                if code_hook is not None:
                    cpu.hook_del(code_hook)
        except BaseException:
            if window_file is not None:
                window_file.close()
            raise
        cpu.refresh_paging()
        if failure is None and read(x.UC_X86_REG_CS) != start_cs and read(x.UC_X86_REG_CR0) & 1:
            # Measured: Unicorn's IRETD to ring 3 leaves QEMU's exception-in-
            # flight marker at 14 without delivering anything, so the next
            # #PF would become #DF. Only an exception during delivery may
            # double fault (Intel 241430-004 ch. 14), so clear it here.
            end_exception_delivery(cpu.active)
        if failure is not None:
            if in_window and instruction_bytes is not None:
                failed_row = _window_record(
                    n, pc, instruction_bytes, before_registers,
                    _register_snapshot(cpu), current_accesses)
                failed_row["outcome"] = "unsupported_reference_operation"
                failed_row["failure_type"] = type(failure).__name__
                failed_row["failure"] = str(failure)
                window_file.write(json.dumps(failed_row, sort_keys=True) + "\n")
            break
        if opcode == 0x0f and cpu.peek(pc+1, 1)[0] == 0xa2:
            # Unicorn identifies its own CPU. Intel 241430-004 pp. 25-73/74,
            # SX948 D1 signature from Intel 243326-001.
            leaf = pre_eax
            values = CPUID_LEAVES[leaf]
            for reg, value in zip((x.UC_X86_REG_EAX, x.UC_X86_REG_EBX,
                                   x.UC_X86_REG_ECX, x.UC_X86_REG_EDX), values):
                cpu.reg_write(reg, value)
        if (opcode == 0x0f and cpu.peek(pc+1, 1)[0] == 0x31 and
                (read(x.UC_X86_REG_EIP) - start_ip) & 0xffff == 2):
            # QEMU reads the host TSC. ASSUMPTION (spec.md): the counter is the
            # number of instructions retired before this one.
            cpu.reg_write(x.UC_X86_REG_EAX, n & 0xffffffff)
            cpu.reg_write(x.UC_X86_REG_EDX, (n >> 32) & 0xffffffff)
        if x87_pre is not None:
            # QEMU calls the host libm here; use the correctly rounded value
            # instead (tb/x87_model.py).
            cw, sw, _, regs = x87_pre
            top = (sw >> 11) & 7
            modeled = x87_model.model(x87[1], cw, regs[top], regs[(top + 1) & 7])
            if modeled:
                _, sw_after, _, regs_after = _x87_state(cpu)
                top_after = (sw_after >> 11) & 7
                for index, value in modeled.items():
                    phys = (top_after + index) & 7
                    if regs_after[phys] != value:
                        cpu.reg_write(x.UC_X86_REG_FP0 + phys,
                                      (value & ((1 << 64) - 1), value >> 64))
                        x87_overrides += 1
        if opcode == 0xf3 and cpu.peek(pc+1, 1)[0] == 0x6d and not fast_forward:
            # Unicorn probes each destination before REP INSW writes it.
            # Exclude probes even outside the captured window.
            assert total_accesses - instruction_access_total_before == 2 * len(events)
            total_accesses -= len(events)
            if capture_current_instruction:
                writes = current_accesses[instruction_access_start:]
                assert len(writes) == 2 * len(events)
                for probe, data, event in zip(writes[::2], writes[1::2], events):
                    assert probe == (*data[:4], 0) and data[0:2] == (n, 1)
                    assert data[3] == 2 and event == (1, 0x1f0, data[4], 2)
                current_accesses[instruction_access_start:] = writes[1::2]
            events.clear()
        if ((opcode == 0x60 or
             (opcode == 0x66 and cpu.peek(pc+1, 1)[0] == 0x60)) and
                (not explore or capture_current_instruction)):
            # Unicorn writes the PUSHA frame low to high. Compare the same
            # eight address/value pairs in Intel 241430-004 p. 25-256 order.
            frame = current_accesses[instruction_access_start:]
            assert len(frame) == 8 and all(t[:2] == (n, 1) for t in frame)
            current_accesses[instruction_access_start:] = sorted(
                frame, key=lambda t: t[2], reverse=True)
        if task_before is not None and cpu.reg_read(x.UC_X86_REG_TR)[0] != task_before:
            # With memory hooks installed, Unicorn 2.1.4 completes a task
            # switch but leaves EIP at the switching instruction (measured
            # on CWSDPMI's JMP 0070:0000; without hooks it loads the TSS
            # EIP). The incoming TSS image still holds the EIP it loaded:
            # offset 20h in a 32-bit TSS, 0Eh in a 16-bit one (ch. 13).
            tss = context_segment_caches(bytes(cpu.context_save()))["tr"]
            if (tss["flags"] >> 8) & 8:
                loaded = int.from_bytes(cpu.linear_read(tss["base"] + 0x20, 4), "little")
            else:
                loaded = int.from_bytes(cpu.linear_read(tss["base"] + 0x0e, 2), "little")
            if read(x.UC_X86_REG_EIP) == start_ip and loaded != start_ip:
                cpu.reg_write(x.UC_X86_REG_EIP, loaded)
        cs = read(x.UC_X86_REG_CS)
        if opcode == 0xea and not read(x.UC_X86_REG_CR0) & 1:
            protected_base = None
        next32 = cpu.code32
        far_opcodes = (0xea, 0xca, 0xcb, 0xcf)
        if (cs != start_cs or opcode in far_opcodes or (
                opcode == 0x66 and cpu.peek(pc + 1, 1)[0] in far_opcodes)) and read(x.UC_X86_REG_CR0) & 1:
            if interrupt_target_base is not None:
                protected_base, next32 = interrupt_target_base
            else:
                # Unicorn's hidden CS cache covers GDT and LDT selectors,
                # task switches and paged descriptor tables.
                code_cache = context_segment_caches(bytes(cpu.context_save()))["cs"]
                protected_base, next32 = code_cache["base"], bool(code_cache["flags"] & 0x400000)
        elif not read(x.UC_X86_REG_CR0) & 1:
            next32 = False
        ip = read(x.UC_X86_REG_EIP) if next32 else read(x.UC_X86_REG_IP)
        after = ((cs << 4) if protected_base is None else protected_base) + ip
        values = cpu.fast_batch(REGS_TUPLE)
        regs = sum((value & 0xffff) << (16*i) for i, value in enumerate(values))
        high = sum((value >> 16) << (16*i) for i, value in enumerate(values))
        if opcode in (0x22, 0x20, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0xa8, 0xa9, 0x24, 0x25, 0x30, 0x31, 0x32, 0x33, 0x84, 0x85) or (
                opcode in (0x80, 0x81, 0x83) and (cpu.peek(pc+1, 1)[0] >> 3 & 7) in (1, 4, 6)):
            mask = 0xffef
        elif opcode in (0xc0, 0xc1, 0x66):
            sub, _, count = cpu.peek(pc+1, 3)
            if opcode != 0x66:
                # Immediate follows the ModR/M displacement in a memory shift.
                modrm = cpu.peek(pc+1, 1)[0]
                disp = (2 if modrm & 7 == 6 else 0, 1, 2, 0)[modrm >> 6]
                count = cpu.peek(pc+2+disp, 1)[0]
                sub = opcode
            if opcode == 0xc1 and cpu.peek(pc+1, 1)[0] >> 3 & 7 == 1:
                if count & 31:
                    mask |= 1
                    mask = mask | 0x800 if count & 31 == 1 else mask & ~0x800
            elif sub == 0x85:
                mask = 0xffef
            elif 0x40 <= sub <= 0x47:
                mask |= 0x8d4
            elif sub == 0x9d:
                mask = 0xffff
            elif sub == 0x0f and cpu.peek(pc+2, 1)[0] == 0xba:
                mask = 0xf72b  # BT, BTR and BTC define CF only among arithmetic flags.
            elif sub in (0x09, 0x25, 0x31, 0x33):
                mask = 0xffef
            elif sub in (0x01, 0x03, 0x3d):
                mask = 0xffff
            elif sub in (0xf7, 0x6b):
                mask = 0xff2b
            elif sub in (0xc0, 0xc1) and count & 31:
                mask = 0xffef if count & 31 == 1 else 0xf7ef
                if count & 31 >= {0xc0: 8, 0xc1: 16, 0x66: 32}[opcode]:
                    mask &= ~1
        elif opcode == 0x6b:
            mask = 0xff2b  # IMUL defines CF and OF.
        elif opcode in (0xf6, 0xf7):
            group = cpu.peek(pc+1, 1)[0] >> 3 & 7
            if group == 3:
                mask = 0xffff
            elif group == 6:
                mask = 0xf72a
            elif group != 2:  # NOT preserves all flags
                mask = 0xffef if group == 0 else 0xff2b
        elif (opcode in (0xf2, 0xf3) and
              cpu.peek(pc+1, 1)[0] in (0xae, 0xa6, 0xa7) and
              total_accesses > instruction_access_total_before):
            mask = 0xffff
        elif opcode == 0x26 and cpu.peek(pc+1, 1)[0] in (0x80, 0x81) and (cpu.peek(pc+2, 1)[0] >> 3 & 7) == 1:
            mask = 0xffef
        elif opcode in (0x26, 0x2e) and cpu.peek(pc+1, 1)[0] in (0x01, 0x80, 0x81, 0x83, 0x3b, 0x03, 0x13, 0x38, 0x39, 0x29, 0x3a, 0x2b):
            mask = 0xffff
        elif opcode == 0x36 and cpu.peek(pc+1, 1)[0] == 0xff and (cpu.peek(pc+2, 1)[0] & 0x30) == 0:
            mask |= 0x8d4
        elif opcode == 0x36 and cpu.peek(pc+1, 1)[0] in (0xc4, 0xc5, 0xff, 0x8e, 0x86, 0x88, 0x8b, 0x89, 0x8c, 0x8a, 0xa0, 0xa1, 0xa2, 0xa3, 0xc6, 0xc7):
            pass  # LDS, far CALL and MOV preserve flags
        elif opcode == 0x36 and cpu.peek(pc+1, 1)[0] == 0x80 and (cpu.peek(pc+2, 1)[0] >> 3 & 7) in (1, 4, 6):
            mask = 0xffef
        elif opcode == 0x36 and cpu.peek(pc+1, 1)[0] == 0x0b:
            mask = 0xffef
        elif opcode == 0x36 and cpu.peek(pc+1, 2) == b'\x66\xff':
            mask |= 0x8d4
        elif opcode in (0x26, 0x2e, 0x36) and cpu.peek(pc+1, 1)[0] in (0xf6, 0xf7) and not cpu.peek(pc+2, 1)[0] & 0x38:
            mask = 0xffef
        elif opcode == 0x26 and cpu.peek(pc+1, 1)[0] in (0x85, 0x22):
            mask = 0xffef
        elif opcode == 0x26 and cpu.peek(pc+1, 1)[0] == 0xf7:
            mask = 0xf72a if (cpu.peek(pc+2, 1)[0] >> 3 & 7) == 6 else 0xff2b
        elif opcode == 0x2e and cpu.peek(pc+1, 1)[0] == 0x0a:
            mask = 0xffef
        elif opcode == 0x2e and cpu.peek(pc+1, 1)[0] == 1:
            mask = 0xffff
        elif opcode in (0x26, 0x2e, 0x36) and (cpu.peek(pc+1, 1)[0] == 0xfe or (
                cpu.peek(pc+1, 1)[0] == 0xff and cpu.peek(pc+2, 1)[0] & 0x30 == 0)):
            mask |= 0x8d4
        elif opcode == 0x9e:
            mask |= 0xd5
        elif opcode == 0xf8:
            mask |= 1
        elif opcode == 0xd0 and cpu.peek(pc+1, 1)[0] >> 3 & 7 in (0, 1, 3):
            mask |= 0x801
        elif opcode == 0xd1 and cpu.peek(pc+1, 1)[0] >> 3 & 7 in (2, 3):
            mask |= 0x801
        elif opcode == 0xd3 and cpu.peek(pc+1, 1)[0] >> 3 & 7 == 0:
            count = start_cl & 31
            if count:
                mask = (mask | 1) & ~0x800
                if count == 1:
                    mask |= 0x800
        elif opcode == 0x67 and cpu.peek(pc+1, 2) in (b"\x66\x23", b"\x80\x65"):
            mask = 0xffef
        elif opcode == 0x23:
            mask = 0xffef
        elif opcode in (0xd0, 0xd1, 0xd2, 0xd3):
            count = 1 if opcode < 0xd2 else read(x.UC_X86_REG_CL) & 31
            if count:
                mask = 0xffef if count == 1 else 0xf7ef
                if count >= (8 if opcode == 0xd2 else 16):
                    mask &= ~1
        elif opcode in (0x11, 0x1d, 0xae, 0x04, 0x13, 0x1b, 0xa6, 0xa7, 0x28, 0x29, 0x2a, 0x2b, 0x36, 0x9d, 0, 1, 2, 3, 5, 0x2c, 0x2d, 0x38, 0x39, 0x3a, 0x3b, 0x3c, 0x3d, 0x80, 0x81, 0x83):
            mask = 0xffff
        elif 0x40 <= opcode <= 0x4f or opcode == 0xfe or (
                opcode == 0xff and cpu.peek(pc+1, 1)[0] & 0x30 == 0):
            mask |= 0x8d4
        if code32:
            mask = _code32_flag_mask(cpu.peek(pc, 15))
        event, port, value, size = events[0] if events else (0, 0, 0, 0)
        row = (pc if n else 0xfffffff0, opcode, after, cs, ip, regs,
               read(x.UC_X86_REG_EFLAGS), event, port, value,
               read(x.UC_X86_REG_DS), read(x.UC_X86_REG_ES), read(x.UC_X86_REG_SS),
               total_accesses, high, mask, size)
        if stats is not None:
            cr0 = read(x.UC_X86_REG_CR0)
            stats_code = cpu.peek(pc, 8)
            stats.retire(n, pc, stats_code, code32, cr0,
                         read(x.UC_X86_REG_CR4), start_cs & 3 if cr0 & 1 else 0,
                         bool(read(x.UC_X86_REG_EFLAGS) & 0x20000), cs != start_cs)
        if x87 is not None and (record_reference or not explore):
            cw, sw, tag, regs = _x87_state(cpu)
            fpu_log.write(f"{n:x} {cw:x} {sw:x} {tag:x} " + " ".join(f"{r:x}" for r in regs) + "\n")
        if record_reference:
            archive.append(row, current_accesses)
        elif not explore:
            transactions.extend(current_accesses)
            rows.append(row)
        if in_window:
            after_registers = _register_snapshot(cpu)
            if instruction_bytes is None:
                raise RuntimeError(
                    f"Unicorn did not report instruction bytes at index {n} ({pc:08x})")
            window_file.write(json.dumps(_window_record(
                n, pc, instruction_bytes, before_registers, after_registers,
                current_accesses), sort_keys=True) + "\n")
        previous_opcode_bytes = bytes(cpu.peek(pc, 2))
        if previous_opcode_bytes[:1] in (b"\x26", b"\x2e", b"\x36", b"\x3e", b"\x66", b"\x67"):
            previous_opcode_bytes = bytes(cpu.peek(pc + 1, 2))
        pc = after
        cpu.select(next32)
        if opcode == 0xf4 and after == row[0] + 1:
            # The next trace row owns the interrupt frame accesses. A HLT at
            # CPL > 0 takes #GP instead and lands in the handler.
            assert read(x.UC_X86_REG_EFLAGS) & 0x200
            assert after == row[0] + 1
            if timer:
                # The next timer tick ends the halt.
                timer_state["countdown"] = 1
                halt_waiting = True
            else:
                current_accesses = []
                pending_accesses = current_accesses
                current_instruction_index = n + 1
                capture_current_instruction = not explore or (
                    trace_window is not None and window_start <= n + 1 < window_end)
                interrupt(cpu, 0x31 if name == "wake" else 8, None)
                pc = (read(x.UC_X86_REG_CS) << 4) + read(x.UC_X86_REG_IP)
    else:
        stop_reason = "instruction_budget_exhausted"
        retired_instructions = instruction_budget
    for side in (fpu_log, exception_log):
        side.close()
    if stop_reason is None:
        stop_reason = "checkpoint_reached" if stop is not None else "instruction_budget_exhausted"
        retired_instructions = n + (1 if failure is None else 0)
    final_state = None
    if state_at_end and state_dir is not None and failure is None:
        final_state = Path(state_dir) / f"state-{retired_instructions}"
        save_checkpoint(retired_instructions, final_state)

    def extend_summary(summary):
        """Fields that exist only for the Quake-era features (none for Doom runs)."""
        if resume is not None:
            summary["start_index"] = start_index
            summary["resumed_from"] = str(resume)
        if final_state is not None:
            summary["final_state"] = str(final_state)
        if stats is not None:
            summary["stats"] = stats.summary()
    if drive and not explore and not record_reference and stop_reason == "checkpoint_reached":
        assert entries == 2 and bio_entries == 2
    if window_file is not None:
        window_file.close()
    Path(output_dir / f"{name}.hex").write_text(
        "".join(f"{b:02x}\n" for b in rom))
    if record_reference:
        try:
            stop_opcode = cpu.peek(pc, 1)[0]
        except UcError as exc:
            raise RuntimeError(
                f"cannot read terminal opcode at physical PC {pc:08x}") from exc
        archive_stop_pc = pc
        if (archive.row_count == 0 and protected_base is None and pc == 0xffff0 and
                read(x.UC_X86_REG_CS) == 0xf000):
            # The scalar trace represents Pentium reset at the aliased bus
            # address FFFFFFF0h; Unicorn maps the ROM at FFFF0h.
            archive_stop_pc = 0xfffffff0
        current_cs = read(x.UC_X86_REG_CS)
        current_ip = read(x.UC_X86_REG_IP) & 0xffff
        failure_bytes = None
        if failure is not None and failed_pc is not None:
            try:
                failure_bytes = cpu.linear_read(
                    failed_pc, 15 if cpu.paging else max(0, min(15, mapped_size - failed_pc))).hex()
            except (UcError, LinearAddressFault):
                pass
        summary = {
            "name": name,
            "stop_reason": stop_reason,
            "x87_libm_overrides": x87_overrides,
            "retired_instructions": retired_instructions,
            "instruction_budget": instruction_budget,
            "checkpoint": None if stop is None else f"0x{stop:08x}",
            "failed_instruction_index": n if failure is not None else None,
            "failed_physical_pc": None if failed_pc is None else f"0x{failed_pc:08x}",
            "failure_type": None if failure is None else type(failure).__name__,
            "failure": None if failure is None else str(failure),
            "bytes_at_failure_pc": failure_bytes,
            "next_cs_ip": f"{current_cs:04x}:{current_ip:04x}",
            "next_physical_pc": f"0x{pc:08x}",
            "next_opcode": f"0x{stop_opcode:02x}",
            "data_accesses_seen": total_accesses,
        }
        if timer:
            (output_dir / f"{name}.irq").write_text(
                "".join(f"{row:x} {vector:x}\n" for row, vector in irq_rows
                        if row >= start_index))
            summary["timer_interrupts"] = len(irq_rows)
        extend_summary(summary)
        archive.finish(rom, archive_stop_pc, stop_opcode, summary)
        return summary
    if explore:
        current_cs = read(x.UC_X86_REG_CS)
        current_ip = read(x.UC_X86_REG_IP) & 0xffff
        failure_bytes = None
        if failure is not None and failed_pc is not None:
            try:
                failure_bytes = cpu.linear_read(
                    failed_pc, 15 if cpu.paging else max(0, min(15, mapped_size - failed_pc))).hex()
            except (UcError, LinearAddressFault):
                pass
        summary = {
            "name": name,
            "stop_reason": stop_reason,
            "x87_libm_overrides": x87_overrides,
            "retired_instructions": retired_instructions,
            "instruction_budget": instruction_budget,
            "checkpoint": None if stop is None else f"0x{stop:08x}",
            "failed_instruction_index": n if failure is not None else None,
            "failed_physical_pc": None if failed_pc is None else f"0x{failed_pc:08x}",
            "failed_instruction_data_accesses": failed_instruction_accesses,
            "failure_type": None if failure is None else type(failure).__name__,
            "failure": None if failure is None else str(failure),
            "bytes_at_failure_pc": failure_bytes,
            "next_cs_ip": f"{current_cs:04x}:{current_ip:04x}",
            "next_physical_pc": f"0x{pc:08x}",
            "data_accesses_seen": total_accesses,
            "window_start": window_start,
            "window_count": window_end - window_start,
        }
        if timer:
            summary["timer_interrupts"] = len(irq_rows)
        extend_summary(summary)
        (output_dir / f"{name}.status.json").write_text(
            json.dumps(summary, indent=2, sort_keys=True) + "\n")
        return summary
    if stop_reason != "checkpoint_reached":
        raise RuntimeError("oracle did not reach expected stop")
    Path(output_dir / f"{name}.mem").write_text(
        "".join(" ".join(f"{v:x}" for v in row) + "\n" for row in transactions))
    Path(output_dir / f"{name}.trace").write_text(
        f"{len(rows)} {stop:x} {cpu.linear_read(stop, 1)[0]:x}\n" +
        "".join(" ".join(f"{v:x}" for v in row) + "\n" for row in rows))


def _mz_entry_signatures(specs):
    """NAME=PATH pairs to the first 12 bytes at each MZ program's CS:IP entry."""
    signatures = {}
    for spec in specs:
        label, _, path = spec.partition("=")
        data = Path(path).read_bytes()
        if data[:2] != b"MZ":
            raise SystemExit(f"{path} is not an MZ executable")
        header = int.from_bytes(data[8:10], "little") * 16
        ip = int.from_bytes(data[20:22], "little")
        cs = int.from_bytes(data[22:24], "little")
        entry = header + cs * 16 + ip
        signatures[label] = data[entry:entry + 12]
    return signatures


def _parse_address(value):
    try:
        return int(value, 0)
    except ValueError as exc:
        raise argparse.ArgumentTypeError("address must be decimal or 0x-prefixed") from exc


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.epilog = (
        "Window indices match the existing trace rows: zero-based from the "
        "first reset-vector opcode, with REP iterations grouped into one row.")
    parser.add_argument("bios", help="pinned BIOS-bochs-legacy image")
    parser.add_argument("vga", nargs="?", help="optional pinned VGA ROM")
    parser.add_argument("disk", nargs="?", help="optional 615/4/17 raw disk image")
    parser.add_argument("--budget", type=int, default=DEFAULT_INSTRUCTION_BUDGET,
                        help=f"retirement budget (default: {DEFAULT_INSTRUCTION_BUDGET})")
    parser.add_argument("--output-dir", type=Path,
                        help="write traces under this directory (default: work)")
    parser.add_argument("--explore", action="store_true",
                        help="continue without the default disk checkpoint and bound retained trace data")
    parser.add_argument("--record-reference", action="store_true",
                        help="stream a reusable full disk reference trace; optionally capture a window too")
    parser.add_argument("--window-start", type=int,
                        help="first zero-based retirement index for --explore or --record-reference")
    parser.add_argument("--window-count", type=int,
                        help="window retirement count; the interval is [start, start + count)")
    parser.add_argument("--checkpoint", type=_parse_address,
                        help="optional physical checkpoint for exploration")
    parser.add_argument("--timer", action="store_true",
                        help="deliver IRQ0 from the programmed PIT divisor and record disk.irq")
    parser.add_argument("--stop-code32", action="store_true",
                        help="stop before the first instruction in a 32-bit code segment")
    parser.add_argument("--resume-state", type=Path,
                        help="resume from a checkpoint directory written by --state-dir")
    parser.add_argument("--state-dir", type=Path,
                        help="directory for state-<index> checkpoints")
    parser.add_argument("--save-state-at", type=int, action="append", default=[],
                        help="save a checkpoint at the top of this retirement index (repeatable)")
    parser.add_argument("--save-state-every", type=int,
                        help="save a checkpoint every N retirements")
    parser.add_argument("--fast-forward", action="store_true",
                        help="with --explore --timer: run natively between interrupts to reach far checkpoints")
    parser.add_argument("--state-at-end", action="store_true",
                        help="save a checkpoint after the last retirement of the budget")
    parser.add_argument("--progress", type=int,
                        help="print a progress line to stderr every N retirements")
    parser.add_argument("--stats", action="store_true",
                        help="collect milestones and opcode histograms into the status JSON")
    parser.add_argument("--stats-exe", action="append", default=[], metavar="NAME=PATH",
                        help="MZ executable whose entry bytes mark an entry_NAME milestone")
    args = parser.parse_args(argv)

    if args.budget <= 0:
        parser.error("--budget must be positive")
    if args.window_start is not None and args.window_start < 0:
        parser.error("--window-start must be zero or greater")
    if args.window_count is not None and args.window_count <= 0:
        parser.error("--window-count must be positive")
    if args.checkpoint is not None and args.checkpoint < 0:
        parser.error("--checkpoint must be a physical address zero or greater")
    if (args.window_start is None) != (args.window_count is None):
        parser.error("--window-start and --window-count must be supplied together")
    if args.explore and args.window_start is None:
        parser.error("--explore requires --window-start and --window-count")
    if args.window_start is not None and not (args.explore or args.record_reference):
        parser.error("--window-start and --window-count require --explore or --record-reference")
    if args.explore and args.disk is None:
        parser.error("--explore requires the optional guest disk image")
    if args.record_reference and args.disk is None:
        parser.error("--record-reference requires the optional guest disk image")
    if args.record_reference and args.explore:
        parser.error("--record-reference and --explore are separate modes")
    if args.stop_code32 and not (args.explore or args.record_reference):
        parser.error("--stop-code32 is only valid with --explore or --record-reference")
    if args.checkpoint is not None and not (args.explore or args.record_reference):
        parser.error("--checkpoint is only valid with --explore or --record-reference")
    if args.record_reference and args.output_dir is None:
        parser.error("--record-reference requires an explicit --output-dir")

    output_dir = args.output_dir or (Path("work/explore") if args.explore else Path("work"))
    if args.record_reference and output_dir.resolve() == Path("work").resolve():
        parser.error("--record-reference output-dir must be separate from work")

    def run_fixture(*fixture_args, **kwargs):
        kwargs.setdefault("instruction_budget", args.budget)
        kwargs.setdefault("output_dir", output_dir)
        return generate(*fixture_args, **kwargs)

    bios = Path(args.bios).read_bytes()
    if hashlib.sha256(bios).hexdigest() != ROM_HASH:
        sys.exit("Expected pinned BIOS-bochs-legacy, see README.md")
    vga = Path(args.vga).read_bytes() if args.vga is not None else None
    if vga is not None and hashlib.sha256(vga).hexdigest() != (
            "157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37"):
        sys.exit("Expected pinned VGA BIOS, see README.md")
    output_dir.mkdir(parents=True, exist_ok=True)
    if vga:
        Path(output_dir / "vga.hex").write_text("".join(f"{b:02x}\n" for b in vga))
    if args.disk is not None:
        from ata import Drive
        image = Path(args.disk).read_bytes()
        if len(image) != 41820 * 512 or image[510:512] != b"\x55\xaa":
            sys.exit("Expected a 615/4/17 raw disk with MBR signature")
        stop = (args.checkpoint if args.explore or args.record_reference else 0x22c71)
        summary = run_fixture(
            bios, "disk", 0, stop, vga, Drive(image),
            instruction_budget=args.budget, output_dir=output_dir,
            trace_window=(args.window_start, args.window_count)
            if args.window_start is not None else None,
            explore=args.explore,
            record_reference=args.record_reference,
            stop_code32=args.stop_code32, timer=args.timer,
            resume=args.resume_state, save_states=args.save_state_at,
            save_state_every=args.save_state_every, state_dir=args.state_dir,
            state_at_end=args.state_at_end, fast_forward=args.fast_forward, progress=args.progress,
            stats=GuestStats(_mz_entry_signatures(args.stats_exe)) if args.stats else None)
        if args.explore or args.record_reference:
            print(json.dumps(summary, sort_keys=True))
        return summary
    for name, response in (("cold", 0), ("warm", 13)):
        run_fixture(bios, name, response, 0xf0c47, vga,
                 instruction_budget=args.budget, output_dir=output_dir)
    # Cross a quadword boundary, exercise AH/CH, negative rel8, signed overflow,
    # a skipped unsupported byte, and stop at an invalid MOV to CS.
    fixture = bytearray(65536)
    fixture[0xfff0:0xfff5] = bytes.fromhex("ea 07 01 00 f0")
    code = bytes.fromhex("b8 80 12 b5 56 88 ec 3c 01 75 01 f4 90 eb 03 e9 05 00 eb fb cc cc cc 8e c8")
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "directed", 0, 0xf0107 + len(code) - 2,
             instruction_budget=args.budget, output_dir=output_dir)

    # Distinct DS/SS/ES, unaligned words, negative BP displacement, high bytes,
    # SP corner cases, reverse and empty REP, then a near call and return.
    code = bytes.fromhex("""
        b8 00 10 8e d8 b8 00 20 8e d0 b8 00 30 8e c0
        bc 00 01 bd 11 00 bb 09 00 be 02 00 bf 07 00
        b8 21 43 89 46 fe 8b 56 fe 89 00 8b 0e 0b 00
        88 27 8a 37 89 83 01 00 8b 5b 01
        54 5a 52 5c 50 5b b9 02 00 fd f3 ab f3 ab fc
        e8 02 00 eb 04 51 5a 90 c3 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "stack", 0, 0xf0107 + len(code) - 1,
             instruction_budget=args.budget, output_dir=output_dir)

    # Store and read AX using every 16-bit ModR/M memory addressing form.
    code = bytearray.fromhex("""
        b8 00 10 8e d8 b8 00 20 8e d0 bb f0 ff bd 10 00 be 20 00 bf 30 00
        b8 ff 7f 83 c0 01 83 c0 ff 8c 1e 21 00 8e 06 21 00
    """)
    for mod in range(3):
        for rm in range(8):
            disp = (b"\x21\x43" if rm == 6 else b"", b"\x80", b"\xfe\xff")[mod]
            for opcode in (0x89, 0x8b):
                code.extend(bytes([opcode, mod << 6 | rm]) + disp)
    code.append(0xf4)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "address", 0, 0xf0107 + len(code) - 1,
             instruction_budget=args.budget, output_dir=output_dir)

    # Both outcomes of each condition across complementary arithmetic cases.
    # All branch targets land on a supported instruction, including fall-through.
    code = bytearray()
    for al, immediate in ((0, 0), (0, 1), (0x80, 1), (0x7f, 0xff), (4, 1)):
        code.extend((0xb0, al, 0x3c, immediate))
        for cc in range(16):
            code.extend((0x70 + cc, 1, 0x90, 0x0f, 0x80 + cc, 1, 0, 0x90))
    code.extend(bytes.fromhex("b8 ff 7f 40 48 b8 ff ff 40 48 66 c1 e0 01 66 c1 e0 20 f4"))
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "conditions", 0, 0xf0107 + len(code) - 1)

    # DX-port input with a nonzero high byte. Exercise signed truncation,
    # full EDX:EAX products, addition flags and shifts.
    code = bytes.fromhex("""
        ba 64 12 b8 ff ff ec b0 ff b3 02 f6 e3 00 d8
        b8 01 80 c1 e0 01 c1 e0 20 b0 81 c0 e8 01 c0 e8 08
        66 b8 ff ff ff 7f 66 6b c8 fe 66 6b d1 ff
        66 b8 ff ff ff ff 66 bb ff ff ff ff 66 f7 e3
        66 01 d0 66 89 c1 66 89 0e 80 04 a0 81 04 a1 82 04 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "arithmetic", 0, 0xf0107 + len(code) - 1)

    # Preserve a nontrivial saved SP, check its skipped POPA slot and issue
    # a far call through a pointer in RAM. The callee executes RETF.
    code = bytes.fromhex("""
        bc 00 20 b8 00 01 bb 22 22 b9 33 33 ba 44 44 bd 55 55 be 66 66 bf 77 77
        60 31 c0 31 db 31 c9 31 d2 31 ed 31 f6 31 ff 61
        c7 06 00 02 00 03 c7 06 02 02 00 f0 ff 1e 00 02 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    fixture[0x300:0x304] = bytes.fromhex("6a ff 58 cb")
    run_fixture(bytes(fixture), "frames", 0, 0xf0107 + len(code) - 1)

    # Non-destructive TEST of register, direct and indexed operands, ES stack
    # round-trip and both directions of LODSB across word boundaries.
    code = bytes.fromhex("""
        bc 00 20 b8 80 81 bb 07 01 89 07 f7 07 01 80 f6 07 80
        f7 06 07 01 01 00 f6 c4 80 f7 c0 00 80 f6 47 01 02
        f7 87 00 00 00 ff 8b 17 8e c0 06 31 c0 8e c0 07
        be 07 01 fc ac ac fd ac ac fc b0 80 fe c8 fe c0
        b8 01 80 d1 e8 c1 e8 0f 05 ff ff 01 c0
        b8 00 80 b9 ff ff f7 e9 b8 ff ff f7 e9 b8 ff 7f f7 e8
        b8 a5 81 c0 e4 01 c0 e0 20 c0 e0 05 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "palette", 0, 0xf0107 + len(code) - 1)

    # REP MOVSB with overlap, zero count and backward traversal. Jump
    # through CS:[BX] to skip HLT. Check subtractions across signed limits.
    code = bytes.fromhex("""
        b8 00 80 2d 01 00 b0 80 2c 01 bb 00 03 89 07 03 07
        be 00 03 bf 01 03 b9 04 00 fc f3 a4 f3 a4 fd
        b9 03 00 bf 10 03 f3 a4 fc bb 00 04 2e ff 27 f4 90 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    fixture[0x400:0x402] = (0x107 + len(code) - 2).to_bytes(2, "little")
    run_fixture(bytes(fixture), "font", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        bc 00 20 b8 00 7f 3c 01 9c 31 c9 9d 80 d4 00
        b0 ff 3c 01 80 d0 01 80 d0 ff f7 d1 0a e0 d0 ec
        bb 00 03 b8 61 62 89 07 bf 00 03 b0 62 b9 03 00
        fc f2 ae b9 00 00 f2 ae bf 01 03 fd b9 03 00 f2 ae
        b0 63 b9 02 00 f2 ae fc f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "scan", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        bb 00 03 b8 00 01 89 07 b8 20 00 89 47 02 c4 3f
        b9 00 00 e3 01 f4 f3 aa b9 03 00 e3 01 fd b0 a5 f3 aa fc
        39 07 39 c3 32 27 32 e0 80 0f 81 80 4f 01 20
        80 8f 02 00 01 80 0e 03 03 40 80 cc 80 f9 fb fa
        66 b8 00 00 00 80 66 3d 01 00 00 00 66 3d 00 00 00 80
        83 f8 ff 83 f8 01 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "probe", 0, 0xf0107 + len(code) - 1)

    # Vector 31h -> F000:0500. A masked second halt ends this test.
    code = bytes.fromhex("""
        bc 00 20 b8 00 05 a3 c4 00 b8 00 f0 a3 c6 00
        66 b8 ff ff ff 7f f9 66 40 66 a3 10 03 66 a1 10 03
        66 bb ff ff ff ff 66 43 fb f4 fa f4
    """)
    fixture[0x107:0x107+len(code)] = code
    fixture[0x500:0x502] = bytes.fromhex("41 cf")
    run_fixture(bytes(fixture), "wake", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 10 00 8e d0 bf 00 02 bb 00 03 b8 ff ff 89 07
        b8 00 80 89 47 02 66 b8 ff ff ff 7f 66 25 ff ff 00 00
        66 b9 00 00 00 80 66 09 c8 36 66 3b 05 36 2b 05
        f9 36 1b 05 36 1b 4d 02 0b 47 02 0b c1 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "delay", 0, 0xf0107 + len(code) - 1)

    # DX:AX / BX, including a quotient of FFFFh. Stop before invalid DIV.
    for name, tail in (("divide_zero", "31 db"), ("divide_overflow", "89 da")):
        code = bytes.fromhex("""
            b8 ff ff ba 01 00 bb 02 00 f7 f3 f9 d1 d0 d1 d8
            99 28 e4 81 e8 34 12 33 c9 23 c8 2b c1
            66 85 c0 b9 00 00 f3 6d
        """ + tail + " f7 f3")
        fixture[0x107:0x107+len(code)] = code
        run_fixture(bytes(fixture), name, 0, 0xf0107 + len(code) - 2)

    code = bytes.fromhex("""
        bb 00 03 c7 07 41 42 c7 47 02 41 43 be 00 03 bf 02 03
        b9 04 00 fc f3 a6 b9 00 00 f3 a6 fd be 02 03 bf 00 03
        b9 01 00 f3 a6 fc b0 80 98 01 07 28 07 38 07 2a 07
        b1 00 d2 e0 b1 08 d2 e0 86 e0 31 d2 b8 07 00
        c7 87 02 00 03 00 f7 67 02 f7 77 02 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "volume", 0, 0xf0107 + len(code) - 1)

    # The faulting DIV never retires. Check its memory read separately.
    for name, value in (("mem_zero", 0), ("mem_overflow", 1)):
        code = bytes.fromhex("bb 00 03 ba 01 00 c7 07") + bytes([value, 0, 0xf7, 0x37])
        fixture[0x107:0x107+len(code)] = code
        run_fixture(bytes(fixture), name, 0, 0xf0107 + len(code) - 2)
        with (output_dir / f"{name}.mem").open("a") as stream:
            # Reset jump, MOV BX, MOV DX, MOV [BX].
            stream.write(f"4 0 300 2 {value:x}\n")

    code = bytes.fromhex("""
        b8 7f 80 2e a3 00 08 f9 2e fe 06 00 08 d0 c4 d0 c0
        2e a2 02 08 bb 00 08 2e 89 47 04 2e 8a 07 93 97 97
        bf 04 03 fd ab 93 ab fc 80 65 02 80 80 25 00 26 3b 45 02 2e 80 3f 80 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "vectors", 0, 0xf0107 + len(code) - 1)

    for name, divisor in (("byte_zero", 0), ("byte_overflow", 1)):
        # 01FFh / BH=2 gives FFh with remainder 1. AH=1 at the second DIV.
        code = bytes.fromhex("b8 ff 01 b7 02 f6 f7 b3") + bytes([divisor, 0xf6, 0xf3])
        fixture[0x107:0x107+len(code)] = code
        run_fixture(bytes(fixture), name, 0, 0xf0107 + len(code) - 2)

    # CS overrides, including a seven-byte store and both carry inputs.
    code = bytes.fromhex("""
        bb 00 08 2e c6 07 81 2e c6 47 01 11 2e c6 87 02 00 55
        2e c7 07 34 12 2e c7 47 02 78 56 2e c7 87 04 00 bc 9a
        2e 8a 07 2e 8a 67 05 f8 d0 dc f9 d0 d8 d0 d8 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "clock", 0, 0xf0107 + len(code) - 1)

    # CS differs from DS. Exercise signed and unsigned overflow, carry
    # preservation, then single copies with zero and nonzero CX.
    code = bytes.fromhex("""
        bb 00 08 2e c7 07 ff 7f f9 2e ff 07 b8 00 80 2e 01 07
        2e 8b 0f 2e 8c 4f 02 c7 07 12 34 be 00 08 bf 00 09
        fc a5 b9 03 00 fd a4 a4 a5 fc f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "calendar", 0, 0xf0107 + len(code) - 1)

    # Save and restore through CS memory, then RETF with six bytes of cleanup.
    code = bytes.fromhex("""
        bc 00 04 bb 00 08 b8 34 12 50 2e 8f 07 2e ff 37 5a
        2e a1 00 08 2e 8e 07 0e
    """)
    target = 0x107 + len(code) + 7
    code += b'\xb8' + target.to_bytes(2, 'little') + bytes.fromhex('50 ca 06 00 f4')
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "cleanup", 0, 0xf0000 + target)

    # Word OR with displaced memory, high byte XOR, ES comparison and load.
    code = bytes.fromhex("""
        bb 00 04 b9 00 10 81 c9 ff 00 80 f5 90 c7 47 02 00 01 09 4f 02
        26 81 3f 00 00 26 81 7f 02 ff 81 26 81 bf 02 00 00 82
        26 8b 57 02 26 8b 07 26 8b b7 02 00 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "partition", 0, 0xf0107 + len(code) - 1)

    # Carry into 7FFFh, borrow from 8000h, unsigned wrap and sign extension.
    code = bytes.fromhex("""
        bb 00 04 c7 07 00 00 b8 ff 7f f9 26 13 07 f9 83 d8 00
        83 d8 ff f9 83 d0 ff b8 ff ff f9 26 13 07 26 03 07 c7 47 02 80 ff
        83 7f 02 80 83 bf 02 00 ff b4 81 d0 cc d0 cc 08 67 02 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "bounds", 0, 0xf0107 + len(code) - 1)

    # LES reads a far pointer from CS. Compare through ES with and without
    # a count and exercise overflow, carry preservation and address modes.
    code = bytes.fromhex("""
        bb 00 08 2e c7 07 00 04 2e c7 47 02 00 10 2e c4 37
        b8 7f ff 26 89 04 26 38 24 89 f7 89 04 33 c9 fc a6
        b9 03 00 fd a6 fc f9 fe 04 fe 4c 01 81 04 80 00
        81 44 02 ff ff 81 84 02 00 01 00 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "link", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        bb 00 08 c7 07 12 34 c7 47 02 56 78 be 02 08 fd ad fc ad
        2e 88 67 04 b4 81 2e 0a 67 04 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "driver", 0, 0xf0107 + len(code) - 1)

    # CS word arithmetic with DS distinct and ES-relative products.
    code = bytes.fromhex("""
        bb 00 08 2e c7 07 00 80 b8 01 00 2e 29 07
        2e 81 3f ff 7f 2e 81 7f 00 00 80 2e 81 bf 00 00 01 00
        c7 07 ff ff 26 f7 27 b8 02 00 26 f7 67 00 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "kernel", 0, 0xf0107 + len(code) - 1)

    # Separate stack, data and extra segments, then jump via DS:[BX].
    code = bytes.fromhex("""
        b8 00 10 8e d0 b8 00 20 8e c0 bb 00 04
        36 c6 07 81 36 c7 47 02 34 12 36 c7 87 04 00 78 56
        36 8a 27 36 a3 06 04 26 88 27 26 8c 57 02
        2e c6 07 80 2e 3a 27
    """)
    target = 0x107 + len(code) + 7
    code += b'\xc7\x07' + target.to_bytes(2, 'little') + bytes.fromhex('ff 27 fa f4')
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "devices", 0, 0xf0000 + target)

    code = bytes.fromhex("""
        33 c0 f7 d8 b8 00 80 f7 d8 bb 00 04 36 c6 07 ff b5 01
        36 00 2f 36 3b 07 26 c7 47 02 01 00 26 2b 47 02
        26 c7 87 04 00 00 80 26 2b 47 04 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "dpb", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 80 83 e8 01 83 e8 ff bf 00 00 83 ef 7f 83 ef 80
        bb 00 01 8e c3 26 a3 3d 02 33 c0 26 a1 3d 02 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "psp", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e c0 bb 00 03 26 c7 07 80 80 26 c7 47 02 00 02
        26 f6 07 80 26 f7 47 00 01 00 26 f7 87 00 00 80 80
        2e f6 06 f0 ff f0 2e f7 06 f0 ff 00 80
        26 c7 07 ff 7f f9 26 ff 07 26 c7 07 ff ff 26 ff 07
        26 c5 37 26 c4 3f f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "handles", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e d0 b8 7f 12 36 a3 01 c0 36 a2 03 c0
        f9 36 fe 06 03 c0 36 a0 03 c0 36 a1 01 c0
        36 c6 06 03 c0 ff 36 fe 06 03 c0 36 c4 3e 01 c0 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "directories", 0, 0xf0107 + len(code) - 1)

    # Direct CALL to F010:0100, with the frame below a wrapped SP.
    code = bytes.fromhex("bc 00 00 f9 9a 00 01 10 f0 f4")
    fixture[0x107:0x107+len(code)] = code
    fixture[0x200:0x204] = bytes.fromhex("b8 34 12 cb")
    run_fixture(bytes(fixture), "far_call", 0, 0xf0107 + len(code) - 1)

    # The near CALL reads the old target at SS:03FE before pushing there.
    code = bytes.fromhex("""
        bb 01 03 c7 07 34 12 f9 87 1f 87 d8 87 c0
        b8 00 01 8e d0 bc 00 04 36 c7 06 fe 03 00 02
        36 ff 16 fe 03 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    fixture[0x200:0x206] = bytes.fromhex("2e fe 0e 00 03 c3")
    fixture[0x300] = 0x80
    run_fixture(bytes(fixture), "exchange", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e d0 bb 01 03 36 c7 07 80 ff 36 83 3f 80
        36 80 7f 01 ff 36 83 bf 00 00 7f 36 8e 07
        c7 47 02 01 00 81 4f 02 00 80 81 a7 02 00 fe 7f f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "allocate", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e d0 bb 01 03 36 c6 07 80 36 f6 07 80
        36 3a 27 36 f6 47 00 7f 36 f6 06 01 03 ff f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "drive", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e d0 8e c0 bb 01 04 b5 ff 36 88 2f 36 88 6f 01
        36 8b 17 26 83 7f 00 ff 26 83 bf 00 00 80 f8 f5 f5
        2e ff 2e 00 03
    """)
    fixture[0x107:0x107+len(code)] = code
    fixture[0x300:0x304] = bytes.fromhex("00 01 10 f0")
    fixture[0x200:0x205] = bytes.fromhex("ea 05 02 00 f0")
    fixture[0x205] = 0xf4
    run_fixture(bytes(fixture), "file_slot", 0, 0xf0205)

    code = bytes.fromhex("""
        b8 00 01 8e d0 b8 00 02 8e c0 bb 01 04
        36 c7 07 11 22 26 c7 07 33 44 ba 55 66 f9
        36 86 17 26 86 77 01 36 8b 0f 26 8b 07 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "media", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e d0 bd 00 04 bb 00 04 c7 07 34 12 c7 47 02 00 02
        26 39 07 26 39 47 02 b8 0f 80 20 67 01 20 e0
        3e c4 76 00 3e c5 7e 00 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "buffer", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e d0 bc 00 04 b8 00 02 8e c0 bb 01 03
        26 c7 07 01 80 26 ff 37 58 a9 00 80 a9 fe 7f f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "bpb", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e d0 bc 00 04 b8 00 02 8e c0 bb 01 03
        26 c7 07 00 80 26 85 07 ba 00 80 26 85 57 00
        36 c7 07 34 12 36 ff 37 8f 47 02 8b 4f 02
        bb ff ff b8 02 ab 2e d7 f4
    """)
    fixture[1] = 0x5a
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "pathname", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 ff 7f 40 b4 ff 9e 9f b4 00 9e 9f
        bc 00 02 ff d4 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    fixture[0x200] = 0xc3
    run_fixture(bytes(fixture), "dispatch", 0, 0xf0107 + len(code) - 1)

    # Mismatch only in the high byte of the second word. Reverse through
    # the equal pair, then repeat with CX zero and compare once without REP.
    code = bytes.fromhex("""
        b8 00 01 8e c0 be 01 03 bf 01 03
        c7 04 01 80 c7 44 02 01 00 26 c7 05 01 80 26 c7 45 02 01 80
        b9 03 00 f3 a7 83 ee 02 83 ef 02 26 c7 05 01 00
        b9 02 00 fd f3 a7 f9 f3 a7 fc a7 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "compare_words", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e d0 bb 01 03 36 c6 07 ff f9 36 80 27 fb
        36 80 77 00 80 36 80 8f 00 00 04
        b8 01 80 b9 00 55 f9 d3 c0 b1 01 d3 c0 b1 10 d3 c0
        b1 1f d3 c0 b1 20 d3 c0 f6 d0 f6 d4 22 c5 88 07 22 27 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "root", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e c0 bb 00 03 26 c7 07 ff ff 26 c7 47 02 00 80
        b9 01 00 26 01 0f 26 83 57 02 ff 26 80 0f 03 26 22 67 02
        ba 00 00 b8 0a 00 26 f7 37 f9 1b c1 f8 c7 07 04 00 1b 07 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "file_read", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("b8 00 01 8e c0 bb 00 03 26 c7 07 00 00 26 f7 37")
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "es_zero", 0, 0xf0107 + len(code) - 3)
    with (output_dir / "es_zero.mem").open("a") as stream:
        stream.write("5 0 1300 2 0\n")

    code = bytes.fromhex("""
        b8 00 01 8e c0 bb 00 03 b9 34 12 26 c7 47 01 78 56
        f9 26 87 4f 01 26 8b 57 01 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "file_close", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e d0 b8 00 02 8e c0 bb 01 03 bd 01 03
        c7 07 00 00 f9 ff 0e 01 03
        c7 46 00 01 00 f8 ff 4e 00
        2e c7 07 00 80 f9 2e ff 0f
        26 c7 87 02 00 10 00 f8 26 ff 8f 02 00 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "dec_word", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        b8 00 01 8e d0 bb 01 03 36 c7 07 ff 7f b9 01 00 36 01 0f
        36 ff 0f f9 36 ff 07 2e c7 07 01 00 2e 3b 0f
        c7 07 34 12 86 2f f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "tables", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        bc 00 08 b8 00 01 8e c0 bb 01 03 26 c7 07 ff 7f 26 83 07 01
        26 81 0f 01 00 26 3a 07 36 38 27 26 fe 07 26 fe 0f
        50 26 8f 47 02 26 a2 10 03 c6 07 22 3e 8b 07 04 7f 80 c4 ff
        80 e8 01 13 c0 d0 e0 bf 01 03 b9 00 00 ae b9 02 00 3c 00
        e0 fe 33 c0 e0 fe 36 f7 07 01 00 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "shell", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        bb 01 03 c7 07 ff ff ba 00 00 f9 11 17 b8 00 80 f9 1d 00 00
        0f 01 e1 db e3 c7 07 7f 07 d9 2f d9 7f 02 db e3 d9 7f 04
        dd 7f 06 c7 07 00 02 c7 47 02 00 f0 ff 2f
    """)
    fixture[0x107:0x107+len(code)] = code
    fixture[0x200] = 0xf4
    run_fixture(bytes(fixture), "extender", 0, 0xf0200)

    code = bytes.fromhex("""
        bc 00 08 66 9c 66 9c 66 5a 66 8b ca 66 0f ba fa 15 66 0f ba fa 12
        66 52 66 9d 66 9c 66 5a 66 33 d1 66 c1 ea 13 66 9d
        66 b8 00 00 00 00 0f a2 0f a2 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "identify", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("""
        bc 00 08 bd 34 12 c8 20 00 00 c9 b8 23 01 8e e0 8e e8
        8c 26 00 03 8c 2e 02 03 0f 01 26 04 03 83 e0 80
        66 0f b7 d8 66 03 d8 c7 06 06 03 00 02 ff 16 06 03 f4
    """)
    fixture[0x107:0x107+len(code)] = code
    fixture[0x200] = 0xc3
    run_fixture(bytes(fixture), "frames32", 0, 0xf0107 + len(code) - 1)

    # Distinct selector and base values expose accidental real-mode addressing.
    # A same-ring gate enters the handler with a dword frame on a word stack.
    code = bytearray()
    for address, words in (
            (0x300, (0x27, 0x500, 0, 0x1ff, 0x600, 0)),
            (0x508, (0xffff, 0, 0x9b0f, 0, 0xffff, 0x1200, 0x9300, 0)),
            (0x518, (0xffff, 0x100, 0x9b0f, 0, 0xffff, 0, 0x9200, 0x8f)),
            (0x788, (0x240, 8, 0x8e00, 0)),
            (0x1500, (0x55, 0x290, 8, 0, 1, 0, 0x300, 0x20))):
        for word in words:
            code += b"\xc7\x06" + address.to_bytes(2, "little") + word.to_bytes(2, "little")
            address += 2
    code += bytes.fromhex("""
        bc 00 08 66 0f 01 16 00 03 0f 01 1e 06 03
        0f 01 e0 0c 01 0f 01 f0 ea 00 02 08 00
    """)
    fixture[0x107:0x107+len(code)] = code
    entry = bytes.fromhex("ba 10 00 8e d2 8e da 8e c2 80 3e 00 03 55 cd 31")
    fixture[0x200:0x200+len(entry)] = entry
    # RETF imm16 discards the first pushed argument. Return to another
    # selector whose cached base is F0100h, so IP=0180h reaches F0280h.
    ret = bytes.fromhex("6a 55 6a 18 b8 80 01 50 ca 02 00")
    fixture[0x210:0x210+len(ret)] = ret
    # Re-enter real mode after the far return, retaining cached CS until JMP.
    resume = bytes.fromhex("0f 20 c0 66 0f ba f0 20 0f 22 c0 ea 00 03 00 f0")
    fixture[0x280:0x284] = bytes.fromhex("ff 2e 02 03")
    # Move a nonzero dword to 1 MiB, then read both words via ES:[EBX+ESI].
    transfer = bytes.fromhex("""
        bb 03 80 c1 cb 01 c1 cb 04 c1 cb 10 c1 cb 20
        bd 02 03 66 8b 5e 04 66 c1 e3 04 66 8b 7e 04 66 c1 e7 04
        c4 76 0a c4 76 0a 67 66 36 a5 66 0f b7 76 08
        26 67 8b 04 33 26 67 8b 54 33 02
    """)
    assert 0x107 + len(code) <= 0x200
    fixture[0x290:0x290+len(transfer+resume)] = transfer + resume
    fixture[0x300:0x30a] = bytes.fromhex("a1 00 03 8e da a1 00 03 9b cc")
    handler = bytes.fromhex("66 60 06 1e bb 34 12 1f 07 66 61 66 cf")
    fixture[0x240:0x240+len(handler)] = handler
    run_fixture(bytes(fixture), "protected", 0, 0xf0309)

    # Reuse the handler at F0240h through 0018:0140 instead of 0008:0240.
    # IRETD must reload the original base to fetch the return at F0210h.
    cross = code.replace(bytes.fromhex("c7 06 88 07 40 02 c7 06 8a 07 08 00"),
                         bytes.fromhex("c7 06 88 07 40 01 c7 06 8a 07 18 00"))
    assert cross != code
    fixture[0x107:0x107+len(cross)] = cross
    run_fixture(bytes(fixture), "cross_gate", 0, 0xf0309)

    # Protected register ADD/ADC: FFFFh + 1 carries into 7FFFh + 0.
    # Repeat with no carry from the low word. Neither pair touches memory.
    carry = bytes.fromhex("""
        b8 ff ff bb 01 00 ba ff 7f b9 00 00
        03 c3 13 d1 03 c3 13 d1 cc
    """)
    pair = fixture.copy()
    pair[0x210:0x210+len(carry)] = carry
    run_fixture(bytes(pair), "protected_carry", 0, 0xf0210 + len(carry) - 1)

    # A byte at the inclusive DS limit succeeds. A word at that offset must
    # stop before any request. Keep the stack in its inherited segment.
    short = code.replace(bytes.fromhex("c7 06 10 05 ff ff"), bytes.fromhex("c7 06 10 05 00 03"))
    assert short != code
    fixture[0x107:0x107+len(short)] = short
    entry = bytes.fromhex("ba 10 00 8e da 8a 06 00 03 3b 06 00 03")
    fixture[0x200:0x200+len(entry)] = entry
    run_fixture(bytes(fixture), "ds_limit", 0, 0xf0209)

    # The offset word fits in DS but the final selector byte does not.
    entry = bytes.fromhex("ba 10 00 8e da c4 1e fe 02")
    fixture[0x200:0x200+len(entry)] = entry
    run_fixture(bytes(fixture), "les_limit", 0, 0xf0205)

    # With ES covering 4 GiB, the last two bytes of a dword at FFFFFFFEh
    # would wrap. Stop before even reading the SS source.
    wrap = code.replace(bytes.fromhex("c7 06 06 15 00 00"), bytes.fromhex("c7 06 06 15 fe ff"))
    wrap = wrap.replace(bytes.fromhex("c7 06 08 15 01 00"), bytes.fromhex("c7 06 08 15 ff ff"))
    fixture[0x107:0x107+len(wrap)] = wrap
    entry = bytes.fromhex("ba 10 00 8e d2 bd 02 03 66 8b 7e 04 6a 20 07 67 66 36 a5")
    fixture[0x200:0x200+len(entry)] = entry
    run_fixture(bytes(fixture), "movsd_limit", 0, 0xf020f)

    # Signed immediate multiply, including -32768 * -1 and -128 extension.
    code = bytes.fromhex("b9 00 80 6b d9 ff 6b c1 01 b9 00 01 6b d1 80 6b c9 7f cc")
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "imul16", 0, 0xf0107 + len(code) - 1)

    code = bytes.fromhex("bc 00 08 6a 01 6a 02 bb 00 02 e8 f3 00 cc")
    fixture[0x107:0x107+len(code)] = code
    # CALL targets 0207h, which jumps to the return at 0200h.
    fixture[0x200:0x203] = bytes.fromhex("c2 04 00")
    fixture[0x207:0x209] = bytes.fromhex("ff e3")
    run_fixture(bytes(fixture), "jump_reg", 0, 0xf0114)

    # SS:[BP-10], DS:[0300h], DS:[BX] and a negative register operand.
    code = bytes.fromhex("""
        bd 0a 03 c7 46 f6 07 80 c1 66 f6 04 8b 46 f6
        c1 26 00 03 01 bb 00 03 c1 27 02 8b 0f
        ba 01 80 c1 fa 01 c1 fa 04 c1 fa 1f c1 fa 20 cc
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "word_shift", 0, 0xf0107 + len(code) - 1)

    # Carry from FFF0h + 30h into 7FFFh, then exercise negative immediates.
    code = bytes.fromhex("""
        c7 06 00 03 f0 ff c7 06 02 03 ff 7f
        83 06 00 03 30 83 16 02 03 00
        bb 00 03 83 07 80 83 57 02 ff 83 87 00 00 60
        8b 07 8b 57 02 cc
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "word_carry", 0, 0xf0107 + len(code) - 1)

    # BP-relative subtraction crosses the signed boundary in both directions.
    code = bytes.fromhex("""
        bd 0c 03 c7 46 f4 00 80 81 7e f4 80 00
        83 6e f4 01 83 6e f4 ff 8b 46 f4 cc
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "word_sub", 0, 0xf0107 + len(code) - 1)

    # ADD sets AF. SHL by 32 preserves it and SHL by one leaves it
    # undefined. Compare the exact FLAGS words stored by Unicorn.
    code = bytes.fromhex("""
        bc 00 08 b8 0f 00 05 01 00 b9 9e 1a
        c1 e1 20 9c 5b d1 e1 9c 5a cc
    """)
    fixture[0x107:0x107+len(code)] = code
    run_fixture(bytes(fixture), "shift_flags", 0, 0xf0107 + len(code) - 1)

if __name__ == "__main__":
    main()
