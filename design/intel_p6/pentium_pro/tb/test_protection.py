"""Self-checking protected-mode images for cases Unicorn does not model.

Each image has one successful HLT. A wrong frame or missing fault executes
UD2 with no #UD or #DF gate installed, which must fail the bench.
"""
import math
import struct
import subprocess
import sys
from pathlib import Path

from keystone import Ks, KS_ARCH_X86, KS_MODE_16, KS_MODE_32

ks = Ks(KS_ARCH_X86, KS_MODE_32)
out = Path("work/protection")
out.mkdir(parents=True, exist_ok=True)


def image(name, body, vector, handler, gate=0x8e, selector=8, at=0x4000, transfers=None, patches=None,
          snoop_read=None, snoop_write=None, peer_byte=None, interrupt=None, seeds=()):
    mem = bytearray(0x10000)
    struct.pack_into("<IIII", mem, 0xffe0, 0x3000, 32, 0, 32)
    # Flat code and data, bounded 32-bit code, user data, 16-bit code.
    for i, d in enumerate([0, 0xcf9b000000ffff, 0xcf93000000ffff,
                           0x409b00000040ff, 0xcff3000000ffff, 0x9b000000ffff,
                           0x82002400000f, 0x4093000000000f,
                           0xcffb000000ffff, 0xec0200085000, 0x890026000067,
                           0xaaaa840000285000]):
        struct.pack_into("<Q", mem, 0x1000 + 8*i, d)
    # LDT at 2400h with a based data segment (index zero is valid)
    # and a code segment. Both start with the accessed bit clear.
    struct.pack_into("<QQ", mem, 0x2400, 0x409200600000ff, 0x409a000000ffff)
    struct.pack_into("<I", mem, 0x6000, 0x12345678)
    struct.pack_into("<HIHI", mem, 0x2000, 95, 0x1000, 511, 0x1800)
    struct.pack_into("<HHBBH", mem, 0x1800 + 8*vector, 0x5000, selector, 0, gate,
                     0xaaaa if gate < 0x88 else 0)

    struct.pack_into("<IH", mem, 0x2604, 0x9000, 0x10)

    def put(addr, data):
        if isinstance(data, str):
            data = bytes(ks.asm(data, addr)[0])
        mem[addr:addr+len(data)] = data

    put(0x3000, "mov esp,0x8000; .byte 15,1,21; .long 0x2000; .byte 15,1,29; .long 0x2006; mov ecx,2; "
                "mov eax,0x4100; xor ebx,ebx; .byte 0xea; .long %d; .short 0x18" % at)
    put(at, body + "; ud2")
    put(0x5000, handler)
    if name in ("pmc_user", "pmc_denied"):
        put(0x5100, "xor ecx,ecx; nop; rdpmc; cmp eax,2; jne bad; int 0x30; bad: ud2")
    if name.startswith("ac_"):
        access = "mov dword ptr ss:[0x6001],eax" if name == "ac_store" else "mov eax,dword ptr ss:[0x6001]"
        put(0x5100, access + "; int 0x30; ud2")
    if name == "smc_alias":
        # Store through a second virtual mapping of the executing line.
        struct.pack_into("<I", mem, 0xa000, 0xb003)
        for i in range(16):
            frame = 4 if i == 14 else i
            struct.pack_into("<I", mem, 0xb000 + 4*i, (frame << 12) | 3)
        put(0x4080, "mov byte ptr [0xe087],0x43; nop; cmp ebx,1; jne bad; hlt; bad: ud2")
    if name == "desc_busy_fault":
        struct.pack_into("<I", mem, 0xa000, 0xb003)
        for i in range(16):
            struct.pack_into("<I", mem, 0xb000 + 4*i, (i << 12) | (1 if i == 1 else 3))
    if name.startswith("mt_split_"):
        struct.pack_into("<I", mem, 0xa000, 0xb003)
        for i in range(16):
            if i == 7 and name.endswith("_fault"):
                continue
            attr = 16 if i in (6, 7) else 0
            access = 1 if i == 7 and name.endswith("_ro") else 3
            struct.pack_into("<I", mem, 0xb000 + 4*i, (i << 12) | attr | access)
        struct.pack_into("<I", mem, 0x6ffe, 0x98765432)
    if name in ("mt_pcd", "mt_pwt"):
        # The walk itself is uncached. Map the two table pages the
        # same way when the test reads their accessed and dirty bits.
        struct.pack_into("<I", mem, 0xa000, 0xb013)
        for i in range(16):
            attr = 16 if i in (4, 10, 11) else 0
            if i == 6:
                attr = 16 if name == "mt_pcd" else 8
            struct.pack_into("<I", mem, 0xb000 + 4*i, (i << 12) | attr | 3)
    if name.startswith("bound_"):
        struct.pack_into("<iihh", mem, 0x601e, -3, 12, -2, 3)
    if name == "branch_exception":
        put(0x4040, "ud2")
    if name == "branch_step":
        put(0x4060, "ud2")
    if name == "debug_execute":
        put(0x4040, "inc ebx; cmp ebx,2; jne 0x4040; cmp edx,2; jne bad; hlt; bad: ud2")
    if name.startswith("vm86_"):
        put(0x5100, bytes.fromhex("43 cd 30 0f 0b"))
    if name.startswith("task_"):
        # Second TSS at 2700h and a GDT task gate. Only the task tests
        # extend the GDT so the existing bounds cases remain unchanged.
        struct.pack_into("<H", mem, 0x2000, 0x6f)
        desc = {"task_16": 0x81002700002b, "task_busy": 0x8b0027000067,
                "task_short": 0x890027000066, "task_absent": 0x090027000067}.get(name, 0x890027000067)
        struct.pack_into("<QQ", mem, 0x1060, desc, 0x850000600000)
        if name == "task_16":
            struct.pack_into("<15H", mem, 0x270e, 0x5200, 2, 0x18, 0, 0, 0, 0x8800, 0, 0,
                             0, 0x10, 0x28, 0x10, 0x10, 0)
            put(0x5200, bytes.fromhex("a3 00 65 cf"))  # MOV [6500h], AX / IRET
        elif name not in ("task_busy", "task_short", "task_absent"):
            struct.pack_into("<19I", mem, 0x271c, 0, 0x5200, 2, 0x9988, 3, 4, 5, 0x8800,
                             7, 8, 9, 0x10, 8, 0x10, 0x10, 0, 0, 0, int(name == "task_trap"))
            if name in ("task_paged", "task_page_fault", "task_save_fault", "task_busy_fault"):
                # The tasks share the GDT, stacks and code, but not page 6.
                for pd in (0xa000, 0xc000):
                    struct.pack_into("<I", mem, pd, (pd + 0x1000) | 3)
                    for page in range(16):
                        frame = 14 if pd == 0xc000 and page == 6 else page
                        struct.pack_into("<I", mem, pd + 0x1000 + 4*page, (frame << 12) | 3)
                struct.pack_into("<I", mem, 0x261c, 0xa000)
                struct.pack_into("<I", mem, 0x271c, 0xc000)
                struct.pack_into("<I", mem, 0xe000, 0xabcdef01)
                if name == "task_save_fault":
                    # The first 16 bytes of the save area are writable.
                    # The next register would land on an absent page.
                    struct.pack_into("<Q", mem, 0x1050, 0x8900efd00067)
                    struct.pack_into("<I", mem, 0xefec, 0xa000)
                    struct.pack_into("<I", mem, 0xb03c, 0)
                if name == "task_busy_fault":
                    # LTR runs before paging. The subsequent nested switch
                    # must set the target busy bit through a read-only GDT.
                    struct.pack_into("<I", mem, 0xb004, 0x1001)
                if name == "task_page_fault":
                    # Incoming TSS crosses into an absent page before
                    # changing TR. No old-task state should be saved yet.
                    struct.pack_into("<Q", mem, 0x1060, 0x89009fd00067)
                    struct.pack_into("<I", mem, 0xb028, 0)
                put(0x5200, "mov eax,cr3; cmp eax,0xc000; jne bad; "
                    "cmp dword ptr [0x6000],0xabcdef01; jne bad; iretd; bad: ud2")
            elif name == "task_error":
                # #GP through an IDT task gate. The CPU pushes only its
                # error code on the new task's stack.
                put(0x5200, "cmp esp,0x87fc; jne bad; cmp dword ptr [esp],0x70; jne bad; "
                    "cmp word ptr [0x2700],0x50; jne bad; hlt; bad: ud2")
            elif name == "task_bad_link":
                put(0x5200, "mov word ptr [0x2700],8; iretd; ud2")
            elif name == "task_bad_ds":
                struct.pack_into("<H", mem, 0x2754, 0x70)
                put(0x5200, "ud2")
            elif name == "task_trap":
                put(0x5200, "ud2")
            else:
                check = ("test ecx,0x4000; jnz bad; cmp byte ptr [0x1055],0x89; jne bad; hlt"
                         if name == "task_jump" else
                         "test ecx,0x4000; jz bad; cmp word ptr [0x2700],0x50; jne bad; "
                         "cmp byte ptr [0x1055],0x8b; jne bad; mov ebx,0xdead; iretd")
                put(0x5200, "cmp eax,0x9988; jne bad; cmp esp,0x8800; jne bad; "
                    "cmp byte ptr [0x1065],0x8b; jne bad; cmp esi,8; jne bad; "
                    "cmp dword ptr [0x2634],0x1234; jne bad; pushfd; pop ecx; " + check + "; bad: ud2")
    if name.startswith("vme_"):
        # TSS at 2600h. The 32-byte redirection map starts at 2680h.
        # INT 30 goes through the guest IVT, INT 31 goes to the monitor.
        struct.pack_into("<H", mem, 0x1050, 0xa0)
        struct.pack_into("<H", mem, 0x2666, 0xa0)
        mem[0x2686] = 2
        struct.pack_into("<HH", mem, 0xc0, 0x200, 0x500)
        put(0x5200, bytes.fromhex("43 9c 5a cf"))  # INC BX, PUSHF, POP DX, IRET
        guest = {
            "vme_return": "fb 9c 58 fa 9c 59 50 9d cd 30 cd 31",
            "vme_pending": "fb",
            "vme_popf": "68 02 02 9d",
            "vme_pushfd": "66 9c",
            "vme_ring0": "cd 31",
        }
        put(0x5100, bytes.fromhex(guest[name] + " 0f 0b"))
    if name.startswith("cache_user_"):
        put(0x5100, name[11:] + "; ud2")
    if name == "pvi":
        put(0x5100, "sti; pushfd; pop eax; cli; pushfd; pop ecx; int 0x30; ud2")
    if name.startswith("io_user"):
        # 32-bit TSS with bitmap at 68h. Port 87h straddles two bytes.
        struct.pack_into("<H", mem, 0x2666, 0x68)
        if name != "io_user_short":
            struct.pack_into("<H", mem, 0x1050, 0x79)
        if name == "io_user_deny":
            mem[0x2679] = 1
        put(0x5100, "in ax,0x87; int 0x30; ud2")
    if name == "inner_call":
        struct.pack_into("<HHBBH", mem, 0x1800 + 8*vector, 0x5200, 8, 0, 0xee, 0)
        put(0x5200, "cmp ebx,1; jne bad; hlt; bad: ud2")
        put(0x5100, "push 22; push 11; .byte 0x9a; .long 0; .short 0x4b; "
                    "cmp esp,0xa000; jne bad; int 0x30; bad: ud2")
    for addr, data in (patches or {}).items():
        put(addr, data)
    path = out / (name + ".bin")
    path.write_bytes(mem)
    # L2 maintenance walks 2048 sets in at least two clocks per set.
    # L2 invalidation takes IDLE + SCAN per set, plus L1 and writebacks.
    # SL264 scans 4096 L2 sets, so even a clean sweep exceeds 6000 clocks.
    watchdog = []
    if name in ("invd", "wbinvd", "sl264_flush") or name.startswith("mt_"):
        watchdog = ["-stall", "12000" if "--sl264" in sys.argv else "6000"]
    command = [sys.argv[1], "-free", "-n", "20000", *watchdog]
    if snoop_read is not None:
        command.extend(["-snoop-read", hex(snoop_read)])
    if snoop_write is not None:
        command.extend(["-snoop-write", hex(snoop_write)])
    if interrupt:
        command.append("-snoop-" + interrupt)
    if peer_byte is not None:
        command.extend(["-peer-byte", *map(hex, peer_byte)])
    if name == "ferr_wait":
        command.append("-ferr")
    if name == "mf_ignne":
        command.append("-ignne")
    if transfers is None:
        subprocess.run([*command, str(path)], check=True)
    else:
        for seed in (None, *seeds):
            timing = [] if seed is None else ["-r", str(seed)]
            result = subprocess.run([*command, *timing, "-v", str(path)], text=True, stdout=subprocess.PIPE)
            print(result.stdout, end="", flush=True)
            result.check_returncode()
            actual = [line for line in result.stdout.splitlines() if line.startswith(("direct ", "lock "))]
            if actual != transfers:
                raise AssertionError(f"{name} seed {seed} expected {transfers}, got {actual}")


for op, body, at in [
        ("jmp", "jmp 0x4100", 0x4000), ("jcc", "je 0x4100", 0x4000),
        ("call", "call 0x4100", 0x4000), ("indirect", "call eax", 0x4000),
        ("loop", "loop 0x4100", 0x40f0), ("span", "mov eax,123", 0x40fc),
        ("fallthrough", "nop", 0x40ff)]:
    ip = 0x4100 if op == "fallthrough" else at
    image(op, body, 13, f"cmp esp,0x7ff0; jne bad; cmp ecx,2; jne bad; "
          f"cmp dword ptr [esp],0; jne bad; cmp dword ptr [esp+4],{ip}; jne bad; "
          "cmp dword ptr [esp+8],0x18; jne bad; hlt; bad: ud2", at=at)

for gate in (0x86, 0x87):
    # 16-bit handler increments BX and returns to 32-bit code with IRET.
    image(f"gate{gate:x}", "int 0x30; cmp ebx,1; jne bad; cmp esp,0x8000; jne bad; "
          "hlt; bad: ud2", 0x30, bytes.fromhex("43 cf"), gate, 0x28)

for cr0, op in [(0x15, "fld1"), (0x19, "fninit"), (0x1b, "wait")]:
    image(f"nm{cr0:x}", f"mov eax,{cr0}; mov cr0,eax; {op}", 7,
          "cmp dword ptr [esp],0x4008; jne bad; hlt; bad: ud2")
image("wait", "mov eax,0x19; mov cr0,eax; wait; hlt", 7, "ud2")
image("clts", "mov eax,0x19; mov cr0,eax; clts; fld1; hlt", 7, "ud2")
image("ldt", "mov eax,0x30; lldt ax; mov eax,4; mov fs,ax; mov edx,fs:[0]; "
      "cmp edx,0x12345678; jne bad; test byte ptr [0x2405],1; jz bad; "
      "hlt; bad: ud2", 13, "ud2")
image("ldt_null", "mov eax,0x30; lldt ax; xor eax,eax; lldt ax; mov eax,4; mov fs,ax",
      13, "cmp dword ptr [esp],4; jne bad; hlt; bad: ud2")
image("ldt_bound", "mov eax,0x30; lldt ax; mov eax,0x14; mov fs,ax",
      13, "cmp dword ptr [esp],0x14; jne bad; hlt; bad: ud2")
image("ldt_code", "mov eax,0x30; lldt ax; .byte 0xea; .long 0x5000; .short 12",
      13, "test byte ptr [0x240d],1; jz bad; hlt; bad: ud2")
image("env_bound", "mov eax,0x38; mov ds,ax; fnstenv [0]", 13,
      "cmp dword ptr [esp],0; jne bad; hlt; bad: ud2")
image("dtr_bound", "mov eax,0x38; mov ds,ax; lgdt [12]", 13,
      "cmp dword ptr [esp],0; jne bad; hlt; bad: ud2")
image("far_bound", ".byte 0x9a; .long 0x4100; .short 0x18", 13,
      "cmp esp,0x7ff0; jne bad; hlt; bad: ud2")
for sel, handler in [(0x48, bytes.fromhex("43 cb")), (0x58, bytes.fromhex("43 cb"))]:
    image(f"call_gate{sel:x}", f".byte 0x9a; .long 0; .short {sel}; cmp ebx,1; jne bad; "
          "cmp esp,0x8000; jne bad; hlt; bad: ud2", 0x30, handler)
image("jump_gate", ".byte 0xea; .long 0; .short 0x48", 0x30,
      "cmp esp,0x8000; jne bad; hlt; bad: ud2")
image("inner_call", "mov eax,0x50; ltr ax; push 0x23; push 0xa000; push 2; push 0x43; "
      "push 0x5100; iretd", 0x30,
      "cmp esp,0x8fe8; jne bad; cmp dword ptr [esp+8],11; jne bad; "
      "cmp dword ptr [esp+12],22; jne bad; inc ebx; .byte 0xca,8,0; bad: ud2")


# A ring-3 caller targets ring 1. Deliver any fault on the independent
# ring-0 stack so the handler can check the original CS:EIP and error.
user_entry = ("mov eax,0x50; ltr ax; push 0x23; push 0xa000; push 2; push 0x43; "
              "push 0x5100; iretd")
for bits in (16, 32):
    for op, instruction in [("int", "int 0x30"), ("call", ".byte 0x9a; .long 0; .short 0x48")]:
        for reason, vector, error in [
                ("short", 10, 0x50), ("null", 10, 0), ("rpl", 10, 0x38),
                ("type", 10, 0x38), ("absent", 12, 0x38), ("space", 12, 0x38),
                ("offset", 13, 0), ("code_absent", 11, 0x28)]:
            # All targets also exceed CS.limit. Neither accessed bit
            # can be written before all descriptor and limit checks pass.
            code = 0x40ba0000004fff
            stack = 0x40b2000000ffff
            ss1 = 0x39
            if reason == "code_absent":
                code &= ~(1 << 47)
                ss1 = 0
            if reason == "null":
                ss1 = 0
            if reason == "rpl":
                ss1 = 0x3b
            if reason == "type":
                stack = 0x4030000000ffff  # read-only as well as absent
            if reason == "absent":
                stack &= ~(1 << 47)
            if reason == "space":
                stack = 0x40b20000007fff
            if bits == 16:
                tss = 0x810026000000 | (8 if reason == "short" else 43)
                stacks = struct.pack("<4H", 0x9000, 16, 0x8800, ss1)
            else:
                tss = 0x890026000000 | (17 if reason == "short" else 103)
                stacks = struct.pack("<4I", 0x9000, 16, 0x8800, ss1)
            patches = {0x1028: struct.pack("<Q", code), 0x1038: struct.pack("<Q", stack),
                       0x1050: struct.pack("<Q", tss), 0x2600 + bits//8: stacks,
                       0x1048: struct.pack("<Q", 0xec0000285200),
                       0x1980: struct.pack("<Q", 0xee0000285200),
                       0x5100: instruction + "; ud2"}
            image(f"priority_{bits}_{op}_{reason}", user_entry, vector,
                  f"cmp dword ptr [esp],{error}; jne bad; cmp dword ptr [esp+4],0x5100; jne bad; "
                  "cmp word ptr [esp+8],0x43; jne bad; cmp dword ptr [esp+16],0xa000; jne bad; "
                  "test byte ptr ss:[0x102d],1; jnz bad; test byte ptr ss:[0x103d],1; jnz bad; "
                  "hlt; bad: ud2", patches=patches)

# A 32-bit gate on a 16-bit TSS reads SP0 at +2 and SS0 at +4.
for op, instruction, frame in [("int", "int 0x30", 20),
                               ("call", ".byte 0x9a; .long 0; .short 0x48", 16)]:
    image("tss16_stack_" + op, user_entry, 0x30,
          f"cmp esp,{0x9000-frame}; jne bad; cmp word ptr [esp+4],0x43; jne bad; "
          f"cmp dword ptr [esp+{frame-8}],0xa000; jne bad; hlt; bad: ud2", gate=0xee,
          patches={0x1050: struct.pack("<Q", 0x81002600002b),
                   0x2602: struct.pack("<HH", 0x9000, 16),
                   0x1048: struct.pack("<Q", 0xec0000085000),
                   0x5100: instruction + "; ud2"})

# On success the ring-1 handler uses its own stack and then enters
# ring 0 via a second gate. The two stack records must be distinct.
for bits, descriptor, stacks in [
        (16, 0x81002600002b, struct.pack("<4H", 0x9000, 16, 0x8800, 0x39)),
        (32, 0x890026000067, struct.pack("<4I", 0x9000, 16, 0x8800, 0x39))]:
    image(f"ring1_tss{bits}", user_entry, 0x31,
          "cmp esp,0x8fec; jne bad; cmp word ptr [esp+4],0x29; jne bad; "
          "cmp dword ptr [esp+12],0x87ec; jne bad; cmp word ptr [esp+16],0x39; jne bad; "
          "hlt; bad: ud2", gate=0xae,
          patches={0x1028: struct.pack("<Q", 0x40bb000000ffff),
                   0x1038: struct.pack("<Q", 0x40b3000000ffff),
                   0x1050: struct.pack("<Q", descriptor), 0x2600 + bits//8: stacks,
                   0x1980: struct.pack("<Q", 0xee0000285200), 0x5100: "int 0x30; ud2",
                   0x5200: "cmp esp,0x87ec; jne bad; cmp dword ptr [esp],0x5102; jne bad; "
                           "cmp word ptr [esp+4],0x43; jne bad; int 0x31; bad: ud2"})

# V2 IRET and RET check the outer stack descriptor before the return
# offset. An absent stack reports #NP for IRET and #SS for RETF.
for op, instruction, flags, absent in [("iret", "iretd", "push 2; ", 11),
                                       ("retf", ".byte 0xcb", "", 12)]:
    for reason, ss, vector, error in [("absent", 0x3b, absent, 0x38),
                                      ("type", 0x43, 13, 0x40),
                                      ("offset", 0x3b, 13, 0)]:
        prefix = f"push {ss}; push 0xa000; " + flags + "push 0x43; push 0x5100; "
        ip = 0x4000 + len(ks.asm(prefix, 0x4000)[0])
        image(f"priority_{op}_{reason}", prefix + instruction, vector,
              f"cmp dword ptr [esp],{error}; jne bad; cmp dword ptr [esp+4],{ip}; jne bad; "
              "test byte ptr [0x1045],1; jnz bad; hlt; bad: ud2",
              patches={0x1040: struct.pack("<Q", 0x40fa0000004fff),
                       0x1038: struct.pack("<Q", 0xcf72000000ffff if reason == "absent" else 0xcff2000000ffff)})

# Replace a prefetched NOP with INC EBX. Repeat across a line boundary
# with a store covering the final byte of one line and the next byte.
image("smc", "mov byte ptr [0x4007],0x43; nop; cmp ebx,1; jne bad; hlt; bad: ud2",
      0x30, "ud2")
image("smc_split", "mov word ptr [0x401f],0x4343; nop; nop; cmp ebx,2; jne bad; hlt; bad: ud2",
      0x30, "ud2", at=0x4016)

image("smc_alias", "mov eax,0xa000; mov cr3,eax; mov eax,cr0; or eax,0x80000000; "
      "mov cr0,eax; jmp 0x4080", 0x30, "ud2")

# Intel V2 table 11-10 and its first-member example, pp. 11-77 to 11-78.
# AP-485 table 9 and SL264 C0. Check MMX and the selected signature.
identity = ("cmp eax,0x633; jne bad; and edx,0x800800; cmp edx,0x800800; jne bad; "
            if "--sl264" in sys.argv else "cmp eax,0x617; jne bad; test edx,0x800000; jnz bad; ")
descriptors = "0x0c040843" if "--sl264" in sys.argv else "0x06040a42"
image("cpuid", "xor eax,eax; cpuid; cmp eax,2; jne bad; cmp ebx,0x756e6547; jne bad; "
      "cmp ecx,0x6c65746e; jne bad; cmp edx,0x49656e69; jne bad; mov eax,1; cpuid; "
      + identity + "mov eax,2; cpuid; cmp eax,0x03020101; jne bad; "
      f"or ebx,ecx; jnz bad; cmp edx,{descriptors}; jne bad; hlt; bad: ud2",
      0x30, "ud2")
image("tsc", "mov ecx,16; mov edx,7; xor eax,eax; wrmsr; rdtsc; cmp edx,7; jne bad; "
      "mov ebx,eax; rdmsr; cmp eax,ebx; jbe bad; hlt; bad: ud2", 0x30, "ud2")
image("pmc", "mov ecx,0xc2; mov eax,-1; xor edx,edx; wrmsr; mov ecx,1; rdpmc; "
      "cmp eax,-1; jne bad; cmp edx,255; jne bad; mov ecx,0x186; xor edx,edx; "
      "mov eax,0x4200c0; wrmsr; nop; nop; xor ecx,ecx; rdpmc; "
      "cmp eax,3; jne bad; hlt; bad: ud2", 0x30, "ud2")


def monitor(event):
    # Keep the measured branches beyond the speculative decode window
    # of WRMSR so they cannot warm the BTB before the counter starts.
    return f"mov ecx,0x186; xor edx,edx; mov eax,{0x420000 | event}; wrmsr; " + "nop; " * 48


# One correctly predicted forward fall-through and one cold taken miss.
# Speculative decode may see additional instructions before the redirect.
pair = "xor eax,eax; jnz bad; jz taken; ud2; taken: "
for event, body, check in [
        (0xc4, pair, "cmp eax,2; jne bad"),
        (0xc5, pair, "cmp eax,1; jne bad"),
        (0xc9, pair, "cmp eax,1; jne bad"),
        (0xca, pair, "cmp eax,1; jne bad"),
        (0xe0, pair, "cmp eax,2; jb bad"),
        (0xe2, pair, "cmp eax,2; jb bad"),
        (0xe4, pair, "test eax,eax; jnz bad"),
        (0xe6, "jmp forward; ud2; forward: ", "test eax,eax; jz bad"),
        (0xd0, pair, "cmp eax,3; jb bad"),
        # Put both instructions on the same fetch line so a miss cannot hide the stall.
        (0xd2, "nop; nop; mov al,1; mov ebx,eax; ", "test eax,eax; jz bad"),
        (0xa2, "mov ebx,3; div ebx; " + "inc edi; " * 64, "test eax,eax; jz bad"),
        (0x06, "mov eax,16; mov ds,ax; mov es,ax; ", "cmp eax,2; jne bad"),
        (0xc6, "nop; ", "test eax,eax; jz bad"),
        (0x400c6, "nop; nop; ", "cmp eax,1; jne bad"),  # one rising edge
        (0x20000c6, "nop; ", "test eax,eax; jnz bad")]:  # CMASK=2
    image(f"pmc_{event:x}", monitor(event) + body + "xor ecx,ecx; rdpmc; " +
          check + "; hlt; bad: ud2", 0x30, "ud2")

# A backward conditional branch is predicted taken on a BTB miss.
# When it falls through, count the miss only in C5h.
for event, count in [(0xc5, 1), (0xca, 0)]:
    image(f"pmc_fall_{event:x}", monitor(event) + "xor eax,eax; jnz 0x4000; xor ecx,ecx; "
          f"rdpmc; cmp eax,{count}; jne bad; hlt; bad: ud2", 0x30, "ud2")

# Train a short jump, then replace it with two NOPs. The stale BTB
# entry predicts a branch ending on the second NOP.
image("pmc_bogus", "jmp patch; xor ecx,ecx; rdpmc; test eax,eax; jz bad; hlt; bad: ud2; "
      "patch: mov word ptr [0x4000],0x9090; " + monitor(0xe4) + "jmp 0x4000", 0x30, "ud2")
image("pmc_sw", monitor(0xc8) + "int 0x30", 0x30,
      "xor ecx,ecx; rdpmc; test eax,eax; jnz bad; hlt; bad: ud2")
# Counter 1 uses the shared enable from selector 0 and a separate event.
image("pmc_dual", "mov ecx,0x187; mov eax,0x200c9; xor edx,edx; wrmsr; " +
      monitor(0xc4) + pair + "xor ecx,ecx; rdpmc; cmp eax,2; jne bad; "
      "inc ecx; rdpmc; cmp eax,1; jne bad; hlt; bad: ud2", 0x30, "ud2")

# CPL3 needs CR4.PCE. Count user instructions only, excluding the
# privileged setup and the sequenced RDPMC itself.
pmc_ring3 = ("mov eax,0x50; ltr ax; mov ecx,0x186; mov eax,0x4100c0; xor edx,edx; wrmsr; "
             "push 0x23; push 0xa000; push 2; push 0x43; push 0x5100; iretd")
image("pmc_user", "mov eax,0x100; mov cr4,eax; " + pmc_ring3, 0x30, "hlt", gate=0xee)
image("pmc_denied", pmc_ring3, 13,
      "cmp dword ptr [esp],0; jne bad; cmp dword ptr [esp+4],0x5103; jne bad; hlt; bad: ud2")

for name, code in [("bad_pmc", "mov ecx,2; rdpmc"), ("bad_msr", "mov ecx,-1; rdmsr")]:
    image(name, code, 13, "cmp dword ptr [esp+4],0x4005; jne bad; hlt; bad: ud2")

# Set CR0.NE, unmask divide-by-zero, and check the non-waiting status
# before FWAIT reports #MF. FDIVP must leave both operands in place.
image("mf", "mov eax,0x31; mov cr0,eax; mov word ptr [0x6100],0x37b; "
      "fldcw [0x6100]; fld1; fldz; .byte 0xde,0xf9; fnstsw ax; "
      "and eax,0xb884; cmp eax,0xb084; jne bad; wait; cmp ebx,1; jne bad; "
      "hlt; bad: ud2", 16, "fnclex; inc ebx; iretd")
# With NE clear the external controller waits 64 clocks after FERR#
# before asserting IGNNE#. WAIT can then retire, with ZE still latched.
image("ferr_wait", "mov eax,0x11; mov cr0,eax; mov word ptr [0x6100],0x37b; "
      "fldcw [0x6100]; fld1; fldz; .byte 0xde,0xf9; wait; fnstsw ax; "
      "test ax,4; jz bad; fnclex; wait; fnstsw ax; test ax,4; jnz bad; hlt; bad: ud2",
      16, "ud2")
# Asserting the pin cannot bypass #MF when NE is set.
image("mf_ignne", "mov eax,0x31; mov cr0,eax; mov word ptr [0x6100],0x37b; "
      "fldcw [0x6100]; fld1; fldz; .byte 0xde,0xf9; wait; ud2", 16,
      "fnstsw ax; test ax,4; jz bad; fnclex; hlt; bad: ud2")
# Invalid conversion to a word must leave the memory destination untouched.
image("mf_store", "mov eax,0x31; mov cr0,eax; mov word ptr [0x6100],0x37e; "
      "fldcw [0x6100]; mov eax,0x7fffffff; mov [0x6200],eax; fild dword ptr [0x6200]; "
      "fistp word ptr [0x6200]; fld1", 16,
      "cmp dword ptr [0x6200],0x7fffffff; jne bad; hlt; bad: ud2")

# Unmasked #O and #U return a register result biased by -/+24576,
# but a failing memory conversion must leave ST0 and memory intact.
# #P completes the operation, including the pop. In every case verify
# #MF at the next WAIT and inspect the committed state in the handler.
def rounding_case(name, cw, instruction, status, check, operand):
    prefix = (f"mov eax,0x31; mov cr0,eax; mov word ptr [0x6100],{cw}; "
              "fldcw [0x6100]; fld xword ptr [0x6200]; " + instruction + "; ")
    ip = 0x4000 + len(ks.asm(prefix, 0x4000)[0])
    image("round_" + name, prefix + "wait", 16,
          f"cmp dword ptr [esp],{ip}; jne bad; fnstsw ax; and ax,0xbaff; "
          f"cmp ax,{status | 0x8080}; jne bad; fnclex; " + check + "; hlt; bad: ud2",
          patches={0x6200: operand, 0x6300: b"\x55"*10})


def extended(exponent, fraction=0):
    return struct.pack("<QH", (1 << 63) | fraction, exponent)


def check_extended(exponent, fraction=0):
    lo, hi = struct.unpack("<II", extended(exponent, fraction)[:8])
    return (f"fstp xword ptr [0x6400]; cmp dword ptr [0x6400],{lo}; jne bad; "
            f"cmp dword ptr [0x6404],{hi}; jne bad; "
            f"cmp word ptr [0x6408],{exponent}; jne bad")


for name, cw, exponent, operation, flag, result in [
        ("overflow", 0x377, 0x7ffe, "fmulp", 8, 0x1fff),
        ("underflow", 0x36f, 1, ".byte 0xde,0xf9", 16, 0x6000)]:
    rounding_case(name, cw, "fld1; fadd st(0),st(0); " + operation,
                  0x3800 | flag, check_extended(result), extended(exponent))
    for size in ("dword", "qword"):
        rounding_case(name + "_" + size, cw, f"fstp {size} ptr [0x6300]",
                      0x3800 | flag, "cmp dword ptr [0x6300],0x55555555; jne bad; "
                      "cmp dword ptr [0x6304],0x55555555; jne bad; " + check_extended(exponent),
                      extended(exponent))

for rc, value in enumerate((2, 1, 2, 1)):
    cw = 0x35f | (rc << 10)
    flag = 0x220 if value == 2 else 0x20
    rounding_case(f"int_{rc}", cw, "fistp dword ptr [0x6300]", flag,
                  f"cmp dword ptr [0x6300],{value}; jne bad", extended(0x3fff, 1 << 62))
    rounding_case(f"bcd_{rc}", cw, ".byte 0xdf,0x35; .long 0x6300", flag,
                  f"cmp dword ptr [0x6300],{value}; jne bad; cmp dword ptr [0x6304],0; jne bad; "
                  "cmp word ptr [0x6308],0; jne bad", extended(0x3fff, 1 << 62))
    rounding_case(f"rnd_{rc}", cw, "frndint", 0x3800 | flag,
                  check_extended(0x3ffe + value), extended(0x3fff, 1 << 62))
    # 1 + 2^-24 is exactly halfway between two binary32 values.
    rounding_case(f"single_{rc}", cw, "fstp dword ptr [0x6300]", 0x220 if rc == 2 else 0x20,
                  f"cmp dword ptr [0x6300],{0x3f800000 + (rc == 2)}; jne bad",
                  extended(0x3fff, 1 << 39))

    # Adding half an ulp to 1 rounds up only for RC=+infinity.
    # Verify all 80 bits after the register result and pop commit.
    for pc, bits in [(0, 24), (2, 53), (3, 64)]:
        fraction = 1 << (64 - bits) if rc == 2 else 0
        rounding_case(f"add_{bits}_{rc}", 0x5f | (pc << 8) | (rc << 10), "fld1; faddp",
                      0x3820 | (0x200 if rc == 2 else 0), check_extended(0x3fff, fraction),
                      extended(0x3fff - bits))

# Protected-mode 28-byte environment: IP, opcode, selectors and operand
# address must survive FNINIT followed by FLDENV.
image("fptr", "fld dword ptr [0x6000]; fnstenv [0x6100]; fninit; fldenv [0x6100]; "
      "fnstenv [0x6200]; cmp dword ptr [0x620c],0x4000; jne bad; "
      "cmp dword ptr [0x6210],0x01050018; jne bad; cmp dword ptr [0x6214],0x6000; "
      "jne bad; cmp word ptr [0x6218],0x23; jne bad; hlt; bad: ud2", 16, "ud2")

image("single_step", "push 0x102; popfd; inc ebx; inc ebx; cmp ebx,2; jne bad; "
      "cmp edx,1; jne bad; hlt; bad: ud2", 1,
      "cmp ebx,1; jne bad; test dword ptr [esp+8],0x100; jz bad; "
      "and dword ptr [esp+8],0xfffffeff; mov edx,1; iretd; bad: ud2")
# A completed REP must clear RF before an immediately following INT.
image("rep_exit", "mov esi,0x6000; mov edi,0x6200; mov ecx,2; .byte 0xf3,0xa5; int 0x30", 0x30,
      "test ecx,ecx; jne bad; test dword ptr [esp+8],0x10000; jnz bad; hlt; bad: ud2")
# A single-step trap between REP iterations restarts at the prefix.
# The handler must see RF and TF together, then let the copy finish.
image("step_rep", "mov esi,0x6000; mov edi,0x6200; mov ecx,2; push 0x102; popfd; "
      ".byte 0xf3,0xa5; cmp ebx,1; jne bad; test ecx,ecx; jne bad; "
      "cmp edi,0x6208; jne bad; cmp dword ptr [0x6200],0x12345678; jne bad; hlt; bad: ud2", 1,
      "cmp dword ptr [esp],0x4015; jne bad; cmp ecx,1; jne bad; "
      "mov eax,[esp+8]; and eax,0x10100; cmp eax,0x10100; jne bad; "
      "and dword ptr [esp+8],0xfffffeff; inc ebx; iretd; bad: ud2")
for privileged in (False, True):
    # IRETD enters 500:100 with its own stack and four data segments.
    # INT 30h either enters the ring-zero gate or faults at low IOPL.
    extra = 0 if privileged else 4
    image("vm86_" + str(privileged),
          "mov eax,0x50; ltr ax; push 0x700; push 0x600; push 0x400; push 0x300; "
          f"push 0x200; push 0x900; push {0x23002 if privileged else 0x20002}; "
          "push 0x500; push 0x100; iretd", 0x30 if privileged else 13,
          f"cmp esp,{0x9000-36-extra}; jne bad; cmp ebx,1; jne bad; "
          f"cmp dword ptr [esp+{extra}],{0x103 if privileged else 0x101}; jne bad; "
          f"cmp dword ptr [esp+{extra+4}],0x500; jne bad; "
          f"test dword ptr [esp+{extra+8}],0x20000; jz bad; "
          f"cmp dword ptr [esp+{extra+12}],0x900; jne bad; "
          f"cmp dword ptr [esp+{extra+16}],0x200; jne bad; "
          f"cmp dword ptr [esp+{extra+20}],0x300; jne bad; "
          f"cmp dword ptr [esp+{extra+24}],0x400; jne bad; "
          f"cmp dword ptr [esp+{extra+28}],0x600; jne bad; "
          f"cmp dword ptr [esp+{extra+32}],0x700; jne bad; hlt; bad: ud2", gate=0xee)

# Check both conversion directions independently, including negative zero
# and the indefinite result of a masked overflow.
for value in (0, -123456789012345678, 999999999999999999):
    sign = 0x8000 if value <= 0 else 0
    digits = int(str(abs(value)), 16)
    encoded = digits | (sign << 64)
    body = f"mov dword ptr [0x6300],{digits & 0xffffffff}; mov dword ptr [0x6304],{digits >> 32 & 0xffffffff}; "
    body += f"mov word ptr [0x6308],{encoded >> 64}; .byte 0xdf,0x25; .long 0x6300; "
    body += "fld st(0); fistp qword ptr [0x6400]; .byte 0xdf,0x35; .long 0x6500; "
    for address, result, size in [(0x6400, value, 8), (0x6500, encoded, 10)]:
        for i in range(0, size, 2):
            body += f"cmp word ptr [{address+i}],{result >> (i*8) & 0xffff}; jne bad; "
    image("bcd_" + str(value), body + "hlt; bad: ud2", 16, "ud2")
image("bcd_overflow", "mov dword ptr [0x6304],0x40000000; fild qword ptr [0x6300]; "
      ".byte 0xdf,0x35; .long 0x6500; cmp dword ptr [0x6506],0xffffc000; jne bad; "
      "fnstsw ax; test eax,1; jz bad; hlt; bad: ud2", 16, "ud2")

# Check the extended arithmetic assist through ordinary P6 single stores.
# All results below are exactly representable or far from a rounding tie.
for opcode, args, answers in [
        (0xe9, [], [math.log2(10)]), (0xea, [], [math.log2(math.e)]),
        (0xeb, [], [math.pi]), (0xec, [], [math.log10(2)]), (0xed, [], [math.log(2)]),
        (0xf0, [0.5], [math.sqrt(2)-1]), (0xf1, [3, 4], [6]),
        (0xf2, [0.5], [1, math.tan(0.5)]), (0xf3, [1, 1], [math.pi/4]),
        (0xf4, [12], [1.5, 3]), (0xf5, [2, 7], [-1, 2]), (0xf8, [2, 7], [1, 2]),
        (0xf9, [3, 0.25], [3*math.log2(1.25)]), (0xfb, [1], [math.cos(1), math.sin(1)]),
        (0xfd, [2, 3], [12, 2]), (0xfe, [1], [math.sin(1)]), (0xff, [1], [math.cos(1)])]:
    body = ""
    for arg in args:
        bits = struct.unpack("<I", struct.pack("<f", arg))[0]
        body += f"mov dword ptr [0x6700],{bits}; fld dword ptr [0x6700]; "
    body += f".byte 0xd9,{opcode}; "
    for result in answers:
        bits = struct.unpack("<I", struct.pack("<f", result))[0]
        body += f"fstp dword ptr [0x6800]; cmp dword ptr [0x6800],{bits}; jne bad; "
    image(f"math_{opcode:x}", body + "hlt; bad: ud2", 16, "ud2")

# DR0 fires before INC. IRETD restores RF for exactly that instruction.
# A second trip must fault again. The handler reads B0 and the saved EIP.
image("debug_execute", "mov eax,0x4040; mov dr0,eax; mov eax,1; mov dr7,eax; "
      "xor edx,edx; jmp 0x4040", 1,
      "cmp dword ptr [esp],0x4040; jne bad; test dword ptr [esp+8],0x10000; jz bad; "
      "mov eax,dr6; test eax,1; jz bad; cmp ebx,edx; jne bad; inc edx; iretd; bad: ud2")
image("debug_gd", "mov eax,0x2000; mov dr7,eax; mov ecx,dr0", 1,
      "mov eax,dr6; test eax,0x2000; jz bad; mov eax,dr7; test eax,0x2000; jnz bad; "
      "hlt; bad: ud2")
image("debug_alias", "mov eax,0x4000; mov dr4,eax; mov ecx,dr6; cmp ecx,0xffff4ff0; "
      "jne bad; mov eax,dr5; cmp eax,0x400; jne bad; hlt; bad: ud2", 1, "ud2")
image("debug_de", "mov eax,8; mov cr4,eax; mov ecx,dr4", 6,
      "cmp dword ptr [esp],0x4008; jne bad; hlt; bad: ud2")

# A write watch must ignore the earlier read. Both access types trap
# after the matching instruction but before the INC that follows.
for name, ctrl, access, check in [
    ("write", 0x10001, "mov ebx,[0x6000]; mov word ptr [0x5fff],0x7a00",
     "cmp byte ptr [0x6000],0x7a"),
    ("read", 0xf0001, "movzx ebx,byte ptr [0x6003]", "cmp ebx,0x12"),
]:
    image("debug_" + name, "mov eax,0x6000; mov dr0,eax; "
          f"mov eax,{ctrl}; mov dr7,eax; xor edx,edx; {access}; inc edx", 1,
          "mov eax,dr6; test eax,1; jz bad; xor eax,eax; mov dr7,eax; "
          f"test edx,edx; jnz bad; {check}; jne bad; hlt; bad: ud2")

# A speculative load skipped by a taken branch cannot trigger a data trap.
# Also check the byte just outside a watched dword.
image("debug_skip", "mov eax,0x6000; mov dr2,eax; mov eax,0x0f000010; mov dr7,eax; "
      "mov ecx,0x100; xor edx,edx; mov eax,0x1000; div ecx; cmp eax,16; je skip; "
      "mov edx,[0x6000]; skip: mov edx,[0x6004]; hlt", 1, "ud2")

# V3 10.4.3–5. BTF ignores ordinary instructions and a not-taken
# conditional. The taken indirect transfer traps at its target. The
# debug handler must see the branch pair intact with BTF and LBR clear.
def msr_equal(msr, value):
    return f"mov ecx,{msr}; rdmsr; cmp eax,{value}; jne bad; test edx,edx; jne bad; "


if "--sl264" in sys.argv:
    # AP-485 section 3.5. Selectors are beyond the GDT limit. Use
    # nonzero RPL bits in the MSR to check masking on both paths.
    sep_setup = ("xor edx,edx; mov ecx,0x174; mov eax,0x83; wrmsr; "
                 "inc ecx; mov eax,0x7800; wrmsr; inc ecx; mov eax,0x5200; wrmsr; ")
    image("sep_msr", "".join(msr_equal(i, 0) for i in range(0x174, 0x177)) +
          sep_setup + msr_equal(0x174, 0x83) + msr_equal(0x175, 0x7800) +
          msr_equal(0x176, 0x5200) + "hlt; bad: ud2", 13, "ud2")
    image("sep_roundtrip", sep_setup + "mov ecx,0x7400; mov edx,0x5100; sti; stc; sysexit",
          13, "ud2", patches={
              0x5100: "pushfd; pop eax; and eax,0x201; cmp eax,0x201; jne bad; "
                      "cmp esp,0x7400; jne bad; mov ax,cs; cmp ax,0x93; jne bad; "
                      "mov ax,ss; cmp ax,0x9b; jne bad; mov ebx,0x12345678; stc; sysenter; bad: ud2",
              0x5200: "pushfd; pop eax; and eax,0x201; cmp eax,1; jne bad; "
                      "cmp esp,0x7800; jne bad; mov ax,cs; cmp ax,0x80; jne bad; "
                      "mov ax,ss; cmp ax,0x88; jne bad; cmp ebx,0x12345678; jne bad; "
                      "mov eax,cr0; hlt; bad: ud2"})
    for op in ("sysenter", "sysexit"):
        # Clear PE in 16-bit code, then reload real-mode CS. The
        # 4-byte IVT entry points at a handler checking the fault IP.
        rm = Ks(KS_ARCH_X86, KS_MODE_16)
        image("sep_real_" + op, sep_setup + ".byte 0xea; .long 0x5300; .short 0x28", 13,
              bytes(rm.asm("pop ax; cmp ax,0x5400; jne bad; hlt; bad: ud2", 0x5000)[0]),
              patches={0x1800 + 4*13: struct.pack("<HH", 0x5000, 0),
                       0x5300: bytes(rm.asm("mov eax,cr0; and al,0xfe; mov cr0,eax; "
                                            ".byte 0xea; .short 0x5400,0", 0x5300)[0]),
                       0x5400: op + "; ud2"})
        for cs in (0, 3):
            image(f"sep_{op}_cs{cs}", f"mov ecx,0x174; mov eax,{cs}; xor edx,edx; wrmsr; jmp 0x4080",
                  13, "cmp esp,0x7ff0; jne bad; cmp dword ptr [esp],0; jne bad; "
                  "cmp dword ptr [esp+4],0x4080; jne bad; hlt; bad: ud2",
                  patches={0x4080: op + "; ud2"})
        image("sep_lock_" + op, ".byte 0xf0; " + op, 6,
              "cmp dword ptr [esp],0x4000; jne bad; hlt; bad: ud2")
    # A bad exit must preserve the ring-three stack. The fault handler
    # uses the TSS stack and verifies that denied writes left CS intact.
    for op in ("sysexit", "rdmsr", "wrmsr"):
        image("sep_user_" + op, sep_setup + "mov eax,0x50; ltr ax; mov ecx,0x174; xor eax,eax; "
              "push 0x23; push 0xa000; push 2; push 0x43; push 0x5100; iretd", 13,
              "cmp dword ptr [esp],0; jne bad; cmp dword ptr [esp+4],0x5100; jne bad; "
              "cmp word ptr [esp+8],0x43; jne bad; cmp dword ptr [esp+16],0xa000; jne bad; "
              "cmp word ptr [esp+20],0x23; jne bad; " + msr_equal(0x174, 0x83) +
              "hlt; bad: ud2", patches={0x5100: op + "; ud2"})


enable_lbr = "mov ecx,0x1d9; xor edx,edx; mov eax,1; wrmsr; "
if "--sl264" in sys.argv:
    image("sep_lbr", sep_setup + enable_lbr + "mov ecx,0x7400; mov edx,0x5100; sysexit",
          13, "ud2", patches={0x5100: "sysenter; ud2",
                              0x5200: msr_equal(0x1db, 0x5100) + msr_equal(0x1dc, 0x5200) +
                              "hlt; bad: ud2"})

image("branch_step", "mov ecx,0x1d9; xor edx,edx; mov eax,3; wrmsr; "
      "mov edi,0x4060; push 0x102; popfd; inc ebx; cmp ebx,1; jne bad; "
      "jmp edi; bad: ud2", 1,
      "cmp ebx,1; jne bad; cmp dword ptr [esp],0x4060; jne bad; "
      + msr_equal(0x1d9, 0) + msr_equal(0x1db, 0x401f) + msr_equal(0x1dc, 0x4060)
      + "hlt; bad: ud2")
image("branch_exception", enable_lbr + "jmp 0x4040", 6,
      msr_equal(0x1dd, 0x400e) + msr_equal(0x1de, 0x4040)
      + msr_equal(0x1db, 0x4040) + msr_equal(0x1dc, 0x5000) + "hlt; bad: ud2")

# The two bench ports delay acceptance and update only the selected bytes.
image("io_immediate", "mov eax,0x12345678; out 0x80,eax; mov eax,0xabcdef98; "
      "out 0x80,al; mov al,0; in al,0x80; cmp eax,0xabcdef98; jne bad; "
      "in eax,0x80; cmp eax,0x12345698; jne bad; hlt; bad: ud2", 13, "ud2")
image("io_dx", "mov edx,0xfe001234; mov eax,0x12345678; out dx,eax; "
      "mov eax,0xabcdef98; out dx,ax; xor ax,ax; in ax,dx; "
      "cmp eax,0xabcdef98; jne bad; in eax,dx; cmp eax,0x1234ef98; jne bad; "
      "hlt; bad: ud2", 13, "ud2")
image("io_break", "mov eax,8; mov cr4,eax; mov eax,0x80; mov dr1,eax; "
      "mov eax,0x200004; mov dr7,eax; out 0x80,al; inc ebx", 1,
      "test ebx,ebx; jnz bad; mov eax,dr6; test eax,2; jz bad; hlt; bad: ud2")
for action in ("allow", "deny", "short"):
    allowed = action == "allow"
    image("io_user_" + action, "mov eax,0x50; ltr ax; push 0x23; push 0xa000; "
          "push 2; push 0x43; push 0x5100; iretd", 0x30 if allowed else 13,
          ("cmp ax,0xffff; jne bad; cmp dword ptr [esp],0x5105" if allowed else
           "cmp dword ptr [esp],0; jne bad; cmp dword ptr [esp+4],0x5100")
          + "; jne bad; hlt; bad: ud2", gate=0xee if allowed else 0x8e)

# String I/O uses the same delayed port. With DF set, OUTSW finishes
# with the low word, then REP INSW writes it on both sides of a line.
image("io_repeat", "mov edx,0x1234; mov esi,0x6002; mov ecx,2; std; "
      ".byte 0xf3,0x66,0x6f; cmp esi,0x5ffe; jne bad; test ecx,ecx; jnz bad; "
      "cld; mov edi,0x641f; mov ecx,2; .byte 0xf3,0x66,0x6d; "
      "cmp edi,0x6423; jne bad; test ecx,ecx; jnz bad; "
      "cmp dword ptr [0x641f],0x56785678; jne bad; hlt; bad: ud2", 13, "ud2")
image("io_wrap", "mov edx,0x80; mov al,0x37; out dx,al; mov edi,0x1234ffff; "
      "mov ecx,0x43210001; .byte 0xf3,0x67,0x6c; cmp edi,0x12340000; jne bad; "
      "cmp ecx,0x43210000; jne bad; cmp byte ptr [0xffff],0x37; jne bad; "
      ".byte 0x67,0x6c; cmp edi,0x12340001; jne bad; cmp byte ptr [0],0x37; "
      "jne bad; hlt; bad: ud2", 13, "ud2")
image("io_outs", "mov edx,0x80; mov esi,0x6000; .byte 0x6f; "
      "cmp esi,0x6004; jne bad; in eax,dx; cmp eax,0x12345678; jne bad; "
      "xor ecx,ecx; mov esi,0; .byte 0xf3,0x6e; test esi,esi; jnz bad; "
      "in eax,dx; cmp eax,0x12345678; jne bad; hlt; bad: ud2", 13, "ud2")
image("io_str_fault", "mov eax,0x38; mov ds,ax; mov esi,0x10; "
      "mov edx,0x80; mov ecx,2; .byte 0xf3,0x6e", 13,
      "cmp dword ptr [esp],0; jne bad; cmp esi,0x10; jne bad; cmp ecx,2; jne bad; "
      "hlt; bad: ud2")

# In VM86 with VME enabled and low IOPL, PUSHF exposes VIF in bit 9.
# Direct INT clears VIF in the virtual handler and IRET restores it.
def enter_vm(flags):
    return ("mov eax,1; mov cr4,eax; mov eax,0x50; ltr ax; "
            "push 0x700; push 0x600; push 0x400; push 0x300; "
            f"push 0x200; push 0x900; push {flags}; push 0x500; push 0x100; iretd")


if "--sl264" in sys.argv:
    image("sep_vm86", sep_setup + enter_vm(0x20202), 13, "ud2", patches={
        0x5100: bytes.fromhex("0f 34 0f 0b"),
        0x5200: "pushfd; pop eax; test eax,0x200; jnz bad; cmp esp,0x7800; jne bad; "
                "mov eax,cr0; hlt; bad: ud2"})


image("vme_return", enter_vm(0x20002), 13,
      "cmp dword ptr [esp+4],0x10a; jne bad; cmp ebx,1; jne bad; "
      "and eax,0x3200; cmp eax,0x3200; jne bad; and ecx,0x3200; cmp ecx,0x3000; jne bad; "
      "test edx,0x200; jnz bad; test dword ptr [esp+12],0x80000; jz bad; "
      "cmp dword ptr [esp+16],0x900; jne bad; hlt; bad: ud2")
for op, ip, sp in [("pending", 0x100, 0x900), ("popf", 0x103, 0x8fe), ("pushfd", 0x100, 0x900)]:
    image("vme_" + op, enter_vm(0x120002), 13,
          f"cmp dword ptr [esp+4],{ip}; jne bad; cmp dword ptr [esp+16],{sp}; jne bad; "
          "test dword ptr [esp+12],0x80000; jnz bad; hlt; bad: ud2")
image("vme_ring0", enter_vm(0x23002), 0x31,
      "cmp dword ptr [esp],0x102; jne bad; hlt; bad: ud2", gate=0xee)
image("pvi", "mov eax,2; mov cr4,eax; mov eax,0x50; ltr ax; "
      "push 0x23; push 0xa000; push 2; push 0x43; push 0x5100; iretd", 0x30,
      "and eax,0x80200; cmp eax,0x80000; jne bad; test ecx,0x80200; jnz bad; "
      "hlt; bad: ud2", gate=0xee)

# Pseudo-descriptor writes span lines and must touch exactly six bytes.
image("store_tables", "mov byte ptr [0x6425],0x7e; .byte 15,1,5; .long 0x641f; "
      ".byte 15,1,13; .long 0x643d; cmp word ptr [0x641f],95; jne bad; "
      "cmp dword ptr [0x6421],0x1000; jne bad; cmp byte ptr [0x6425],0x7e; jne bad; "
      "cmp word ptr [0x643d],511; jne bad; cmp dword ptr [0x643f],0x1800; jne bad; "
      "hlt; bad: ud2", 13, "ud2")
image("store_selectors", "mov eax,0x30; lldt ax; mov eax,0x50; ltr ax; "
      ".byte 15,0,5; .long 0x6400; .byte 15,0,13; .long 0x6402; "
      "cmp dword ptr [0x6400],0x500030; jne bad; mov eax,0xbeef0000; "
      ".byte 0x66,15,0,0xc0; cmp eax,0xbeef0030; jne bad; "
      ".byte 15,0,0xc8; cmp eax,0x50; jne bad; xor eax,eax; lldt ax; "
      ".byte 15,0,0xc3; test ebx,ebx; jnz bad; hlt; bad: ud2", 13, "ud2")
image("machine_status", "mov eax,0x0e; .byte 15,1,0xf0; .byte 15,1,0xe1; "
      "cmp ecx,0x1f; jne bad; mov word ptr [0x6400],0; .byte 15,1,53; .long 0x6400; "
      ".byte 15,1,37; .long 0x6402; cmp word ptr [0x6402],0x11; jne bad; "
      "hlt; bad: ud2", 13, "ud2")
image("store_limit", "mov eax,0x38; mov ds,ax; .byte 15,1,5; .long 0xb", 13,
      "cmp dword ptr [esp],0; jne bad; hlt; bad: ud2")

# A nested switch leaves the caller busy. IRET saves the callee with
# NT clear and resumes the instruction following the original transfer.
start_task = "mov eax,0x50; ltr ax; mov ebx,0x1234; "
for name, call in [("call", ".byte 0x9a; .long 0; .short 0x60"),
                   ("gate", ".byte 0x9a; .long 0; .short 0x68"),
                   ("int", "int 0x30")]:
    image("task_" + name, start_task + call + "; cmp ebx,0x1234; jne bad; "
          "cmp dword ptr [0x2734],0xdead; jne bad; test dword ptr [0x2724],0x4000; jnz bad; "
          "cmp byte ptr [0x1065],0x89; jne bad; mov eax,cr0; test eax,8; jz bad; "
          ".byte 15,0,0xc8; cmp eax,0x50; jne bad; hlt; bad: ud2",
          0x30, "ud2", gate=0x85, selector=0x60)
jump_task = start_task + ".byte 0xea; .long 0; .short 0x60"
image("task_jump", jump_task, 13, "ud2")
image("task_16", start_task + ".byte 0x9a; .long 0; .short 0x60; "
      "cmp word ptr [0x6500],0x18; jne bad; cmp byte ptr [0x1065],0x81; jne bad; "
      "hlt; bad: ud2", 13, "ud2")
for name, vector in [("busy", 13), ("short", 10), ("absent", 11)]:
    image("task_" + name, jump_task, vector,
          "cmp dword ptr [esp],0x60; jne bad; cmp byte ptr [0x1055],0x8b; jne bad; "
          "hlt; bad: ud2")
image("task_trap", jump_task, 1,
      "cmp dword ptr [esp],0x5200; jne bad; mov eax,dr6; test eax,0x8000; jz bad; hlt; bad: ud2")

image("task_error", start_task + "mov ax,0x70; mov ds,ax", 13, "ud2", gate=0x85, selector=0x60)
image("task_bad_link", start_task + ".byte 0x9a; .long 0; .short 0x60", 10,
      "cmp dword ptr [esp],8; jne bad; cmp byte ptr [0x1065],0x8b; jne bad; hlt; bad: ud2")
image("task_bad_ds", jump_task, 10,
      "cmp dword ptr [esp],0x70; jne bad; cmp dword ptr [esp+4],0x5200; jne bad; "
      "cmp eax,0x9988; jne bad; hlt; bad: ud2")

# ZF reports selector visibility. A rejected query preserves the destination.
image("verify", "mov eax,8; stc; verr ax; jnz bad; jnc bad; verw ax; jz bad; "
      "mov ax,0x10; verw ax; jnz bad; mov ax,0x13; verr ax; jz bad; "
      "mov ax,0x50; verr ax; jz bad; xor eax,eax; verr ax; jz bad; hlt; bad: ud2", 13, "ud2")
image("rights", "mov eax,0x10; lar ebx,eax; jnz bad; and ebx,0xf0ff00; cmp ebx,0xc09300; jne bad; "
      "mov ax,0x48; lar ebx,eax; jnz bad; lsl edx,eax; jz bad; cmp edx,0; jne bad; "
      "mov ax,0x60; lar edx,eax; jz bad; cmp edx,0; jne bad; hlt; bad: ud2", 13, "ud2")
image("limits", "mov eax,0x30; lldt ax; mov word ptr [0x6001],4; verw word ptr [0x6001]; jnz bad; "
      "mov edx,0x12340000; lsl dx,word ptr [0x6001]; jnz bad; cmp edx,0x123400ff; jne bad; "
      "test byte ptr [0x2405],1; jnz bad; mov eax,8; lsl ecx,eax; jnz bad; cmp ecx,-1; jne bad; "
      "mov ax,0x50; lsl ecx,eax; jnz bad; cmp ecx,0x67; jne bad; hlt; bad: ud2", 13, "ud2")

# ARPL always uses r/m16, including under a 32-bit operand default.
image("arpl", "mov eax,0xabcd0010; mov ebx,3; stc; arpl ax,bx; jnz bad; jnc bad; "
      "cmp eax,0xabcd0013; jne bad; arpl ax,bx; jz bad; mov bx,1; arpl ax,bx; jz bad; "
      "cmp eax,0xabcd0013; jne bad; hlt; bad: ud2", 13, "ud2")
image("arpl_mem", "mov eax,3; arpl word ptr [0x6000],ax; jnz bad; "
      "cmp dword ptr [0x6000],0x1234567b; jne bad; arpl word ptr [0x6000],ax; jz bad; "
      "hlt; bad: ud2", 13, "ud2")

# INVD discards the private copy. WBINVD has to push both levels to
# external memory before an ensuing INVD can discard another write.
image("invd", "mov dword ptr [0x6000],7; invd; cmp dword ptr [0x6000],0x12345678; "
      "jne bad; hlt; bad: ud2", 13, "ud2")
image("wbinvd", "mov dword ptr [0x6000],7; mov dword ptr [0x6ffc],0x13572468; "
      "mov dword ptr [0x7000],9; wbinvd; mov dword ptr [0x6000],8; invd; "
      "cmp dword ptr [0x6000],7; jne bad; cmp dword ptr [0x6ffc],0x13572468; jne bad; "
      "cmp dword ptr [0x7000],9; jne bad; hlt; bad: ud2", 13, "ud2")

if "--sl264" in sys.argv:
    # Every address selects set 127. Each dirty way must be scanned,
    # including the last entry, before WBINVD reports completion.
    lines = [0x5fe0, 0x6fe0, 0x7fe0, 0x8fe0]
    writes = "".join(f"mov dword ptr [{addr}],{addr}; " for addr in lines)
    clobber = "".join(f"mov dword ptr [{addr}],0; " for addr in lines)
    checks = "".join(f"cmp dword ptr [{addr}],{addr}; jne bad; " for addr in lines)
    image("sl264_flush", writes + "wbinvd; " + clobber + "invd; " + checks +
          "hlt; bad: ud2", 13, "ud2")

for op in ("invd", "wbinvd"):
    image("cache_user_" + op, "mov eax,0x50; ltr ax; push 0x23; push 0xa000; "
          "push 2; push 0x43; push 0x5100; iretd", 13,
          "cmp dword ptr [esp],0; jne bad; cmp dword ptr [esp+4],0x5100; jne bad; hlt; bad: ud2")

paged_task = (start_task + "mov eax,0xa000; mov cr3,eax; mov eax,cr0; or eax,0x80000000; "
              "mov cr0,eax; cmp dword ptr [0x6000],0x12345678; jne bad; "
              ".byte 0x9a; .long 0; .short 0x60; ")
image("task_paged", paged_task + "mov eax,cr3; cmp eax,0xa000; jne bad; "
      "cmp dword ptr [0x6000],0x12345678; jne bad; hlt; bad: ud2", 14, "ud2")
image("task_page_fault", paged_task + "bad: ud2", 14,
      "cmp dword ptr [esp],0; jne bad; mov eax,cr2; cmp eax,0xa000; jne bad; "
      "cmp byte ptr [0x1065],0x89; jne bad; cmp dword ptr [0x2620],0; jne bad; hlt; bad: ud2")

# Keep the old task restartable on faults anywhere in the save sequence.
# Repair the mapping and retry the same far call through IRETD.
for name, address, error, saved_ip, pte, value in [
    ("task_save_fault", 0xf000, 2, 0xeff0, 0xb03c, 0xf003),
    ("task_busy_fault", 0x1065, 3, 0x2620, 0xb004, 0x1003),
]:
    image(name, paged_task.replace("0x80000000", "0x80010000") +
          "cmp ebx,0x1234; jne bad; cmp dword ptr [0x6100],1; jne bad; hlt; bad: ud2", 14,
          f"cmp dword ptr [esp],{error}; jne bad; mov eax,cr2; cmp eax,{address}; jne bad; "
          f"cmp dword ptr [{saved_ip}],0; jne bad; cmp word ptr [0x2700],0; jne bad; "
          "str ax; cmp ax,0x50; jne bad; cmp byte ptr [0x1055],0x8b; jne bad; "
          "cmp byte ptr [0x1065],0x89; jne bad; inc dword ptr [0x6100]; "
          f"mov dword ptr [{pte}],{value}; invlpg [{address}]; add esp,4; iretd; bad: ud2")

# The test device at port 501h reports errors from bank 2. The error IP
# is asynchronous. The return point must still be restartable.
mc_enable = ("mov eax,0x40; mov cr4,eax; mov ecx,0x17b; mov eax,-1; mov edx,-1; wrmsr; "
             "mov ecx,0x408; wrmsr; mov edx,0x501; ")
# V3 16.3.2.1 and 16.3.3. The two legacy P5 aliases read bank zero.
# Writing MC0_CTL updates only the implemented POWERON fields.
image("mc_poweron", "mov ecx,0x2a; rdmsr; cmp eax,0xde; jne bad; "
      "mov eax,0x41; wrmsr; mov ecx,0x400; rdmsr; cmp eax,0x41; jne bad; "
      "mov eax,-1; mov edx,-1; wrmsr; mov ecx,0x2a; rdmsr; cmp eax,0xdf; jne bad; "
      "test edx,edx; jnz bad; hlt; bad: ud2", 13, "ud2")
image("mc_legacy", "mov edx,0x501; mov eax,0x810; out dx,eax; "
      "mov ecx,1; rdmsr; cmp eax,0x810; jne bad; cmp edx,0x84000000; jne bad; "
      "xor ecx,ecx; rdmsr; cmp eax,0x23456789; jne bad; cmp edx,1; jne bad; "
      "mov ecx,0x401; xor eax,eax; xor edx,edx; wrmsr; mov ecx,1; rdmsr; "
      "or eax,edx; jnz bad; hlt; bad: ud2", 13, "ud2")
for index, value in [(0, 0), (1, 0), (0x2a, 0x20), (0x400, 1)]:
    prefix = f"mov ecx,{index}; mov eax,{value}; xor edx,edx; "
    ip = 0x4000 + len(ks.asm(prefix, 0x4000)[0])
    image(f"mc_reserved_{index:x}", prefix + "wrmsr", 13,
          f"cmp dword ptr [esp],0; jne bad; cmp dword ptr [esp+4],{ip}; jne bad; hlt; bad: ud2")
image("mc_cap", "mov eax,1; cpuid; and edx,0x4080; cmp edx,0x4080; jne bad; "
      "mov ecx,0x179; rdmsr; cmp eax,0x105; jne bad; test edx,edx; jnz bad; "
      "mov ecx,0x411; rdmsr; or eax,edx; jnz bad; hlt; bad: ud2", 13, "ud2")
image("mc_corrected", mc_enable + "mov eax,0x20123; out dx,eax; out dx,eax; "
      "mov ecx,0x409; rdmsr; cmp edx,0xd4000000; jne bad; cmp eax,0x123; jne bad; "
      "mov ecx,0x40a; rdmsr; cmp eax,0x23456789; jne bad; cmp edx,1; jne bad; "
      "mov ecx,0x409; xor eax,eax; xor edx,edx; wrmsr; rdmsr; or eax,edx; jnz bad; "
      "hlt; bad: ud2", 18, "ud2")
image("mc_delivery", mc_enable + "mov eax,0xa0123; out dx,eax; cmp ebx,1; jne bad; "
      "mov ecx,0x17a; rdmsr; test eax,eax; jnz bad; hlt; bad: ud2", 18,
      "mov ecx,0x17a; rdmsr; cmp eax,5; jne bad; mov ecx,0x409; rdmsr; "
      "cmp edx,0xb4000000; jne bad; cmp eax,0x123; jne bad; "
      "xor eax,eax; xor edx,edx; wrmsr; mov ecx,0x17a; wrmsr; inc ebx; iretd; bad: ud2")
for name, op in [("cap_write", "mov ecx,0x179; wrmsr"), ("bad_status", "mov ecx,0x409; mov eax,1; wrmsr"),
                 ("misc", "mov ecx,0x40b; rdmsr"), ("no_addr", "mov ecx,0x40e; rdmsr")]:
    image("mc_" + name, op, 13, "cmp dword ptr [esp],0; jne bad; hlt; bad: ud2")

# BOUND faults on the instruction. INTO traps at its successor.
bound32 = ".byte 0x62,0x15; .long 0x601e; "  # EDX, pair straddles a cache line
bound16 = ".byte 0x66,0x62,0x35; .long 0x6026; "  # SI
image("bound_inclusive", "mov edx,-3; stc; " + bound32 + "jnc bad; mov edx,12; " + bound32 +
      "mov esi,0x1234fffe; " + bound16 + "hlt; bad: ud2", 5, "ud2")
for name, code in [("low", "mov edx,-4; " + bound32), ("high", "mov edx,13; " + bound32),
                   ("word", "mov esi,0x12340004; " + bound16)]:
    image("bound_" + name, code, 5, "cmp dword ptr [esp],0x4005; jne bad; hlt; bad: ud2")
image("into_clear", "xor eax,eax; .byte 0xce; hlt", 4, "ud2")
image("into_trap", "mov eax,0x7fffffff; add eax,1; .byte 0xce; cmp ebx,1; jne bad; hlt; bad: ud2",
      4, "cmp dword ptr [esp],0x4009; jne bad; test dword ptr [esp+8],0x800; jz bad; inc ebx; iretd; bad: ud2")

# Alignment checks apply only when CPL=3, CR0.AM=1 and EFLAGS.AC=1.
for name, am, ac in [("load", True, True), ("store", True, True),
                     ("no_am", False, True), ("no_ac", True, False)]:
    fault = am and ac
    image("ac_" + name, "mov eax,0x50; ltr ax; mov eax,cr0; "
          + ("or eax,0x40000; " if am else "") +
          "mov cr0,eax; push 0x23; push 0xa000; push " + ("0x40002" if ac else "2") +
          "; push 0x43; push 0x5100; iretd", 17 if fault else 0x30,
          ("cmp dword ptr [esp],0; jne bad; cmp dword ptr [esp+4],0x5100; jne bad; "
           "cmp dword ptr ss:[0x6000],0x12345678; jne bad; hlt; bad: ud2" if fault else
           "cmp eax,0x123456; jne bad; hlt; bad: ud2"), gate=0x8e if fault else 0xee)

# A faulting UC read must not trigger a device side effect. Only the
# handler's aligned read is visible on the direct port.
image("ac_uc", "mov ecx,0x200; mov eax,0x6000; xor edx,edx; wrmsr; "
      "inc ecx; mov eax,0xfffff800; mov edx,15; wrmsr; "
      "mov eax,0x50; ltr ax; mov eax,cr0; or eax,0x40000; mov cr0,eax; "
      "push 0x23; push 0xa000; push 0x40002; push 0x43; push 0x5100; iretd", 17,
      "cmp dword ptr [esp],0; jne bad; cmp dword ptr [esp+4],0x5100; jne bad; "
      "cmp dword ptr ss:[0x6000],0x12345678; jne bad; hlt; bad: ud2",
      transfers=["lock granted", "lock released", "direct 0 R 6000 0000000f"])

# A single BSP with the local APIC at its default address.
lapic = "mov edi,0xfee00000; mov dword ptr [edi+0xf0],0x1ff; "
for event, check in [(0xc7, "test eax,eax; jz bad"), (0xc8, "cmp eax,1; jne bad")]:
    image(f"pmc_{event:x}", lapic + monitor(event) +
          "mov dword ptr [edi+0x300],0x40030; nop; nop; sti; nop; again: jmp again", 0x30,
          "xor ecx,ecx; rdpmc; " + check + "; hlt; bad: ud2")
image("apic_base", "mov ecx,0x1b; rdmsr; cmp eax,0xfee00900; jne bad; test edx,edx; jnz bad; "
      "mov eax,0xfed00900; wrmsr; mov edi,0xfed00000; cmp dword ptr [edi+0x30],0x40011; jne bad; "
      "mov dword ptr [edi+0x80],0x32; cmp dword ptr [edi+0x80],0x32; jne bad; "
      "mov eax,0xfed00100; wrmsr; mov eax,0xfed00900; wrmsr; rdmsr; test eax,0x800; jnz bad; "
      "mov eax,1; cpuid; test edx,0x200; jnz bad; hlt; bad: ud2", 13, "ud2")
for source, trigger in [
        ("self", "mov dword ptr [edi+0x300],0x40030; "),
        ("timer", "mov dword ptr [edi+0x320],0x30; mov dword ptr [edi+0x3e0],11; "
                  "mov dword ptr [edi+0x380],64; "),
        ("pmu", "mov dword ptr [edi+0x340],0x30; mov ecx,0xc1; mov eax,-4; wrmsr; "
                "mov ecx,0x186; mov eax,0x520079; xor edx,edx; wrmsr; ")]:
    image("apic_" + source, lapic + trigger + "sti; nop; again: test ebx,ebx; jz again; "
          "cli; cmp ebx,1; jne bad; test dword ptr [edi+0x110],0x10000; jnz bad; "
          + ("test dword ptr [edi+0x340],0x10000; jz bad; " if source == "pmu" else "") +
          "hlt; bad: ud2", 0x30,
          "test dword ptr [edi+0x110],0x10000; jz bad; mov dword ptr [edi+0xb0],0; "
          "inc ebx; iretd; bad: ud2")

# Write a split line, discard both caches without writeback and verify
# the result in backing memory. WB lines would lose the new value.
direct_store = ("mov dword ptr [0x601e],0x76543210; invd; "
                "cmp dword ptr [0x601e],0x76543210; jne bad; hlt; bad: ud2")
image("mt_cap", "mov ecx,0xfe; rdmsr; cmp eax,0x508; jne bad; test edx,edx; jnz bad; "
      "mov ecx,0x2ff; rdmsr; cmp eax,0x806; jne bad; hlt; bad: ud2", 13, "ud2")
for kind in (0, 1, 4, 5):
    image("mt_range_" + str(kind), "mov ecx,0x20e; mov eax,%d; xor edx,edx; wrmsr; "
          "inc ecx; mov eax,0xfffff800; mov edx,15; wrmsr; rdmsr; cmp edx,15; jne bad; "
          "cmp eax,0xfffff800; jne bad; " % (0x6000 | kind) + direct_store, 13, "ud2")
image("mt_fixed", "mov ecx,0x250; mov eax,0x06060600; mov edx,0x06060606; wrmsr; "
      "mov ecx,0x2ff; mov eax,0xc06; xor edx,edx; wrmsr; " + direct_store, 13, "ud2")
image("mt_disabled", "mov ecx,0x2ff; xor eax,eax; xor edx,edx; wrmsr; " + direct_store, 13, "ud2")
image("mt_cd", "mov eax,cr0; or eax,0x40000000; mov cr0,eax; " + direct_store, 13, "ud2")
for name, reg, bits in [("type", 0x200, 2), ("mask", 0x201, 1), ("high", 0x2ff, 0x1000),
                        ("fixed_type", 0x26f, 0x03000000), ("cap_write", 0xfe, 0)]:
    image("mt_bad_" + name, f"mov ecx,{reg}; mov eax,{bits}; xor edx,edx; wrmsr", 13,
          "cmp dword ptr [esp],0; jne bad; hlt; bad: ud2")

for name in ("mt_pcd", "mt_pwt"):
    image(name, "mov eax,0xa010; mov cr3,eax; mov eax,cr0; or eax,0x80000000; mov cr0,eax; "
          "mov dword ptr [0x601e],0x76543210; invd; cmp dword ptr [0x601e],0x76543210; jne bad; "
          "mov eax,[0xb018]; and eax,0x60; cmp eax,0x60; jne bad; "
          "test dword ptr [0xa000],0x20; jz bad; hlt; bad: ud2", 14, "ud2")



def page_type(page, kind):
    """Program a single 4 KiB variable MTRR."""
    return (f"mov ecx,0x200; mov eax,{(page << 12) | kind}; xor edx,edx; wrmsr; "
            "inc ecx; mov eax,0xfffff800; mov edx,15; wrmsr; ")


for kind in (1, 4, 5):
    setup = page_type(6, kind)
    if kind == 1:
        image("mt_wc", setup +
              "mov dword ptr [0x6000],0x12345678; mov dword ptr [0x6004],0xabcdef01; "
              "mov word ptr [0x6003],0x9876; mov byte ptr [0x601f],0x5a; "
              "cmp dword ptr [0x6000],0x76345678; jne bad; "
              "cmp dword ptr [0x6004],0xabcdef98; jne bad; "
              "cmp byte ptr [0x601f],0x5a; jne bad; hlt; bad: ud2", 13, "ud2",
              transfers=["direct 1 W 6000 800000ff", "direct 1 R 6000 0000000f",
                         "direct 1 R 6000 000000f0", "direct 1 R 6000 80000000"])
    else:
        image(f"mt_clean_{kind}", setup + "invd; " +
              "mov eax,[0x6000]; cmp eax,0x12345678; jne bad; cmp eax,[0x6000]; jne bad; "
              "mov byte ptr [0x6001],0xff; cmp dword ptr [0x6000],0x1234ff78; jne bad; "
              "hlt; bad: ud2", 13, "ud2",
              transfers=[f"direct {kind} R 6000 ffffffff", f"direct {kind} W 6000 00000002",
                         f"direct {kind} R 6000 ffffffff"])

# The first half is UC. A fault on the upper page must suppress both
# transfers. With both pages present, read each half exactly once.
split = ("mov esp,0x9000; mov eax,0xa000; mov cr3,eax; mov eax,cr0; or eax,0x80000000; "
         "mov cr0,eax; mov eax,[0x6ffe]; ")
image("mt_split_fault", split + "ud2", 14,
      "cmp dword ptr [esp],0; jne bad; mov eax,cr2; cmp eax,0x7000; jne bad; hlt; bad: ud2",
      transfers=[])
image("mt_split_ok", split + "cmp eax,0x98765432; jne bad; hlt; bad: ud2", 14, "ud2",
      transfers=["direct 0 R 6fe0 c0000000", "direct 0 R 7000 00000003"])

if "--sl264" in sys.argv:
    # Both halves are UC. Each may be transferred only once, even if
    # the first line changes while the second grant is withheld.
    mm_pages = split.split("mov eax,[0x6ffe]")[0]
    mm_trace = ["direct 0 R 6fe0 f0000000", "direct 0 R 7000 0000000f"]
    mm_data = {0x6ffc: struct.pack("<II", 0x12345678, 0x98765432)}
    mm_check = ("movd eax,mm1; cmp eax,0x12345678; jne bad; psrlq mm1,32; "
                "movd eax,mm1; cmp eax,0x98765432; jne bad; emms; hlt; bad: ud2")
    image("mt_split_mmx_peer", mm_pages + "movq mm1,[0x6ffc]; " + mm_check, 14, "ud2",
          transfers=mm_trace, patches=mm_data, snoop_read=0x6fe0, peer_byte=(0x6ffc, 0xac))
    image("mt_split_mmx_store", mm_pages + "movq mm1,[0x6008]; movq [0x6ffc],mm1; "
          "movq mm1,[0x6ffc]; " + mm_check, 14, "ud2",
          transfers=["direct 0 R 6000 0000ff00", "direct 0 W 6fe0 f0000000",
                     "direct 0 W 7000 0000000f", *mm_trace],
          patches={0x6008: mm_data[0x6ffc]})
    # Return once without repairing the missing page. The second
    # handler installs a UC mapping. Only the successful attempt may
    # consume device bytes, and the original MM value must survive.
    image("mt_split_mmx_retry_fault", mm_pages +
          "xor ebx,ebx; mov eax,0x13579bdf; movd mm1,eax; jmp 0x4080", 14,
          "cmp dword ptr [esp],0; jne bad; cmp dword ptr [esp+4],0x4080; jne bad; "
          "movd eax,mm1; cmp eax,0x13579bdf; jne bad; inc ebx; cmp ebx,1; je retry; "
          "cmp ebx,2; jne bad; mov dword ptr [0xb01c],0x7013; invlpg [0x7000]; "
          "retry: add esp,4; iretd; bad: ud2", transfers=mm_trace,
          patches={**mm_data, 0x4080: "movq mm1,[0x6ffc]; cmp ebx,2; jne bad; " + mm_check})
    # Force a restart at 4080h. Remap both pages, leaving a distinct
    # sentinel at the old low address. The interrupt arrives after the
    # low grant on the retry. Only the handler can exit the spin loop.
    for write in (False, True):
        direction = "store" if write else "load"
        op = "movq [0x6ffc],mm1" if write else "movq mm1,[0x6ffc]"
        initial = "movq mm1,[0x5800]" if write else "pxor mm1,mm1"
        for low_uc, interrupt in ((True, "nmi"), (True, "intr"), (False, None)):
            low = 0xc013 if low_uc else 0xc003
            repair = (f"cmp dword ptr [esp],{2 if write else 0}; jne bad; "
                      "cmp dword ptr [esp+4],0x4080; jne bad; mov eax,cr2; "
                      "cmp eax,0x7000; jne bad; inc ebx; cmp ebx,1; jne bad; "
                      f"mov dword ptr [0xb018],{low}; mov dword ptr [0xb01c],0xd013; "
                      "invlpg [0x6000]; invlpg [0x7000]; add esp,4; iretd; bad: ud2")
            code = op + "; "
            patches = {0x5800: mm_data[0x6ffc], 0x6ffc: bytes.fromhex("deadbeef")}
            if not write:
                patches[0xcffc] = mm_data[0x6ffc]
            trace = ["direct 0 R d000 0000000f"]
            if low_uc:
                trace.insert(0, "direct 0 R cfe0 f0000000")
            else:
                # Compare through the identity alias of the new WB frame.
                code += "cmp dword ptr [0xcffc],0x12345678; jne bad; "
            grants = {}
            if interrupt:
                vector = 2 if interrupt == "nmi" else 0x30
                grants["snoop_write" if write else "snoop_read"] = 0xcfe0
                patches[0x1800 + 8*vector] = struct.pack("<HHBBH", 0x5200, 8, 0, 0x8e, 0)
                patches[0x5200] = ("cmp dword ptr [esp],0x4087; jne bad; "
                                   "test dword ptr [esp+8],0x200; jz bad; inc ebx; "
                                   "add dword ptr [esp],2; iretd; bad: ud2")
                code += "spin: jmp spin; "
            code += f"cli; cmp ebx,{2 if interrupt else 1}; jne bad; "
            if write:
                code += "movq mm1,[0x6ffc]; "
            patches[0x4080] = code + mm_check
            writes = [t.replace(" R ", " W ") for t in trace] if write else []
            # For the interrupt cases begin with a WB low page. The
            # fault handler must see the old sentinel even for stores.
            if interrupt:
                patches[0xb018] = struct.pack("<I", 0x6003)
                repair = "cmp dword ptr [0x6ffc],0xefbeadde; jne bad; " + repair
            image(f"mt_split_mmx_{direction}_{interrupt or 'wb'}_fault",
                  mm_pages + initial + "; sti; jmp 0x4080", 14, repair,
                  transfers=writes + trace, patches=patches, interrupt=interrupt,
                  seeds=range(423, 439), **grants)
    image("mt_split_mmx_store_ro", mm_pages +
          "mov eax,cr0; or eax,0x10000; mov cr0,eax; movq [0x6ffc],mm1", 14,
          "cmp dword ptr [esp],3; jne bad; mov eax,cr2; cmp eax,0x7000; jne bad; "
          "hlt; bad: ud2", transfers=[])
    for op, error in (("movq mm1,[0x6ffc]", 0), ("movq [0x6ffc],mm1", 2)):
        image(f"mt_split_mmx_{error}_fault", mm_pages + op, 14,
              f"cmp dword ptr [esp],{error}; jne bad; mov eax,cr2; cmp eax,0x7000; jne bad; "
              "hlt; bad: ud2", transfers=[])
    for op in ("punpcklbw", "punpcklwd", "punpckldq", "movd"):
        image(f"mt_split_mmx_{op}_fault", mm_pages + f"{op} mm1,[0x6ffc]; emms; hlt",
              14, "ud2", transfers=mm_trace[:1])
    # No UC read or write is allowed when the waiting operation takes #MF.
    for direction, op in (("load", "movq mm1,[0x6000]"), ("store", "movq [0x6000],mm1")):
        image("mt_mmx_pending_" + direction, page_type(6, 0) +
              "mov eax,0x31; mov cr0,eax; mov word ptr [0x5800],0x37b; fldcw [0x5800]; "
              "fld1; fldz; .byte 0xde,0xf9; jmp 0x4080", 16,
              "cmp dword ptr [esp],0x4080; jne bad; hlt; bad: ud2",
              patches={0x4080: op + "; ud2"}, transfers=[])


# Block the second direct grant while another bus agent invalidates
# the first line. Device bytes are consumed once. Cacheable bytes must
# be fetched again. The upper page is UC in all four cases.
for kind in (0, 1, 4, 5):
    setup = page_type(6, kind)
    low = f"direct {kind} R 6fe0 " + ("c0000000" if kind < 4 else "ffffffff")
    pte = {0xb018: struct.pack("<I", 0x6003)}
    image(f"mt_split_snoop_{kind}", setup + split +
          "cmp eax,0x98765432; jne bad; hlt; bad: ud2", 14, "ud2",
          transfers=[low] * (1 if kind < 4 else 2) + ["direct 0 R 7000 00000003"],
          patches=pte, snoop_read=0x6fe0)
    # The competing agent changes a byte while it owns the line. A
    # completed device read must keep the original value. A subsequent
    # independent access must see the new byte in either case.
    expected = "98765432" if kind < 4 else "987654ac"
    image(f"mt_split_peer_read_{kind}", setup + split +
          f"cmp eax,0x{expected}; jne bad; cmp byte ptr [0x6ffe],0xac; jne bad; hlt; bad: ud2",
          14, "ud2", patches=pte, snoop_read=0x6fe0, peer_byte=(0x6ffe, 0xac),
          transfers=[low] * (1 if kind < 4 else 2) + ["direct 0 R 7000 00000003"] +
                    ([f"direct {kind} R 6fe0 40000000"] if kind < 4 else []))
    image(f"mt_split_{kind}_fault", setup + split + "ud2", 14,
          "cmp dword ptr [esp],0; jne bad; mov eax,cr2; cmp eax,0x7000; jne bad; hlt; bad: ud2",
          transfers=[], patches=pte)

# A split store translates both pages before either half can become
# visible. Exercise both orders, including the ordinary WB cache path.
for kind in (0, 1, 4, 5, 6):
    for page in (6, 7):
        if kind == 0 and page == 7:
            continue
        setup = page_type(page, kind)
        pte = {0xb000 + 4*page: struct.pack("<I", (page << 12) | 3)}
        store = setup + split.replace("mov eax,[0x6ffe]", "mov dword ptr [0x6ffe],0xabcdef01")
        trace = []
        for op in ("W", "R"):
            for i, addr, mask in [(6, "6fe0", "c0000000"), (7, "7000", "00000003")]:
                mt = kind if i == page else 0
                if mt != 6:
                    be = "ffffffff" if op == "R" and mt in (4, 5) else mask
                    trace.append(f"direct {mt} {op} {addr} {be}")
        image(f"mt_split_store_{page}_{kind}", store +
              "mov eax,[0x6ffe]; cmp eax,0xabcdef01; jne bad; hlt; bad: ud2",
              14, "ud2", transfers=trace, patches=pte)
        if page == 6 and kind != 6:
            # The low write completes before the peer takes the line.
            # Replaying it would clobber the peer byte.
            image(f"mt_split_peer_store_{kind}", store +
                  "mov eax,[0x6ffe]; cmp eax,0xabcdefac; jne bad; hlt; bad: ud2",
                  14, "ud2", transfers=trace, patches=pte, snoop_write=0x6fe0,
                  peer_byte=(0x6ffe, 0xac))
        if page == 6:
            read_mask = "ffffffff" if kind in (4, 5) else "c0000000"
            image(f"mt_split_store_{kind}_fault", store + "ud2", 14,
                  "cmp dword ptr [esp],2; jne bad; mov eax,cr2; cmp eax,0x7000; jne bad; "
                  "cmp word ptr [0x6ffe],0x5432; jne bad; hlt; bad: ud2",
                  transfers=[] if kind == 6 else [f"direct {kind} R 6fe0 {read_mask}"], patches=pte)

# V3 7.1.2.2. Emit the prefix explicitly so the assembler cannot
# canonicalize away a deliberately illegal combination.
for op, encoding in [
    ("nop", "0x90"), ("reg", "1,0xc0"), ("cmp", "0x39,3"),
    ("bt", "15,0xa3,3"), ("mov", "0x89,3"), ("src", "3,3"),
    ("cpuid", "15,0xa2"),
]:
    image("lock_bad_" + op, ".byte 0xf0," + encoding, 6,
          "cmp dword ptr [esp],0x4000; jne bad; hlt; bad: ud2", transfers=[])

locked = ["lock granted", "lock released"]
image("lock_rmw", "mov ebx,0x6000; .byte 0xf0; add [ebx],ecx; stc; .byte 0xf0; adc [ebx],ecx; "
      ".byte 0xf0; xadd [ebx],ecx; cmp ecx,0x1234567d; jne bad; mov eax,0x1234567f; "
      ".byte 0xf0; cmpxchg [ebx],ecx; jne bad; .byte 0xf0; btr dword ptr [ebx],2; "
      "jnc bad; cmp dword ptr [ebx],0x12345679; jne bad; hlt; bad: ud2", 13, "ud2",
      transfers=locked * 5)
image("lock_cx8", "mov eax,[0x6000]; xor edx,edx; .byte 0xf0; cmpxchg8b [0x6000]; "
      "jne bad; cmp dword ptr [0x6004],2; jne bad; hlt; bad: ud2", 13, "ud2", transfers=locked)
image("lock_xchg", "mov ecx,0x200; mov eax,0x6000; xor edx,edx; wrmsr; inc ecx; "
      "mov eax,0xfffff800; mov edx,15; wrmsr; mov eax,0x12345678; xchg [0x601e],eax; "
      "test eax,eax; jnz bad; cmp dword ptr [0x601e],0x12345678; jne bad; hlt; bad: ud2",
      13, "ud2", transfers=["lock granted", "direct 0 R 6000 c0000000", "direct 0 R 6020 00000003",
                           "direct 0 W 6000 c0000000", "direct 0 W 6020 00000003", "lock released",
                           "direct 0 R 6000 c0000000", "direct 0 R 6020 00000003"])
image("mt_split_lock_fault", split.replace("mov eax,[0x6ffe]", "xchg [0x6ffe],eax"), 14,
      "cmp dword ptr [esp],2; jne bad; mov eax,cr2; cmp eax,0x7000; jne bad; hlt; bad: ud2",
      transfers=locked)

# The second page is present but read-only. Even the first UC read would
# have observable side effects. Verify both translations before either.
for op, body, trace in [("xchg", "xchg [0x6ffe],eax", locked),
                        ("add", "add [0x6ffe],eax", []),
                        ("shift", "shl dword ptr [0x6ffe],1", [])]:
    image("mt_split_" + op + "_ro",
          split.replace("0x80000000", "0x80010000").replace("mov eax,[0x6ffe]", body), 14,
          "cmp dword ptr [esp],3; jne bad; mov eax,cr2; cmp eax,0x7000; jne bad; "
          "mov eax,[0xb01c]; and eax,0x60; cmp eax,0x20; jne bad; hlt; bad: ud2",
          transfers=trace)

# Uncached LDT. Only the first load needs to update the accessed bit.
# The descriptor must be fetched again after the delayed grant.
image("desc_access", "mov eax,0x30; lldt ax; mov ecx,0x200; mov eax,0x2000; xor edx,edx; "
      "wrmsr; inc ecx; mov eax,0xfffff800; mov edx,15; wrmsr; mov eax,4; mov fs,ax; "
      "mov gs,ax; cmp dword ptr gs:[0],0x12345678; jne bad; hlt; bad: ud2", 13, "ud2",
      transfers=["direct 0 R 2400 000000ff", "lock granted", "direct 0 R 2400 000000ff",
                 "direct 0 W 2400 00000020", "lock released", "direct 0 R 2400 000000ff"])
image("desc_busy", "mov eax,0x50; ltr ax; cmp byte ptr [0x1055],0x8b; jne bad; "
      "str ax; cmp ax,0x50; jne bad; hlt; bad: ud2", 13, "ud2", transfers=locked)
image("desc_busy_fault", "mov esp,0x9000; mov eax,0xa000; mov cr3,eax; mov eax,cr0; "
      "or eax,0x80010000; mov cr0,eax; mov eax,0x50; ltr ax", 14,
      "cmp dword ptr [esp],3; jne bad; mov eax,cr2; cmp eax,0x1055; jne bad; "
      "str ax; test ax,ax; jnz bad; cmp byte ptr [0x1055],0x89; jne bad; hlt; bad: ud2",
      transfers=locked)
