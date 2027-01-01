"""Protected-mode MMX images with one reachable success HLT each."""
import struct
import subprocess
import sys
from pathlib import Path

from keystone import Ks, KS_ARCH_X86, KS_MODE_32

ks = Ks(KS_ARCH_X86, KS_MODE_32)
out = Path("work/p2-images")
out.mkdir(parents=True, exist_ok=True)


def test(name, setup, operation, vector, checks="", paging=False):
    image = bytearray(0x10000)
    struct.pack_into("<IIII", image, 0xffe0, 0x3000, 32, 0, 32)
    struct.pack_into("<QQQQQ", image, 0x1000, 0, 0xcf9b000000ffff, 0xcf93000000ffff, 0, 0xcff3000000ffff)
    struct.pack_into("<HIHI", image, 0x2000, 39, 0x1000, 511, 0x1800)
    struct.pack_into("<HHBBH", image, 0x1800+8*vector, 0x5000, 8, 0, 0x8e, 0)
    struct.pack_into("<I", image, 0x6ffc, 0x12345678)

    if vector == 17:
        # User code, TSS and the kernel stack for a CPL3 alignment trap.
        struct.pack_into("<H", image, 0x2000, 55)
        struct.pack_into("<QQ", image, 0x1028, 0xcffb000000ffff, 0x890026000067)
        struct.pack_into("<IH", image, 0x2604, 0x9000, 0x10)

    def put(addr, code):
        data = bytes(ks.asm(code, addr)[0])
        image[addr:addr+len(data)] = data

    start = """mov esp,0x9000; .byte 15,1,21; .long 0x2000
.byte 15,1,29; .long 0x2006; mov ax,16; mov ds,ax; mov ss,ax"""
    if paging:
        struct.pack_into("<I", image, 0xa000, 0xb003)
        for i in range(16):
            if i != 7:
                struct.pack_into("<I", image, 0xb000+4*i, 4096*i+3)
        start += "; mov eax,0xa000; mov cr3,eax; mov eax,0x80000011; mov cr0,eax"
    put(0x3000, start + "; " + setup + "; jmp 0x4000")
    put(0x4000, operation + "; ud2")
    frame = "cmp dword ptr [esp],0x4000; jne bad"
    if vector == 17:
        frame = ("cmp dword ptr [esp],0; jne bad; cmp dword ptr [esp+4],0x4000; jne bad; "
                 "cmp dword ptr ss:[0x6ffc],0x12345678; jne bad")
    if paging:
        err = 2 if name == "split-store" else 0
        frame = (f"cmp dword ptr [esp],{err}; jne bad; cmp dword ptr [esp+4],0x4000; jne bad; "
                 "mov eax,cr2; cmp eax,0x7000; jne bad; cmp dword ptr [0x6ffc],0x12345678; jne bad")
    put(0x5000, frame + "; " + checks + "; jmp 0x5100; bad: ud2")
    put(0x5100, "hlt")
    path = out / (name + ".bin")
    path.write_bytes(image)
    subprocess.run([sys.argv[1], "-free", "-expect-hlt", "0x5100", str(path)], check=True)


test("em", "mov eax,0x15; mov cr0,eax", "pxor mm0,mm0", 6)
test("ts", "mov eax,0x19; mov cr0,eax", "emms", 7)
test("bad-shift", "nop", ".byte 0x0f,0x73,0xe0,1", 6)
test("locked", "nop", ".byte 0xf0,0x0f,0xfc,0xc1", 6)
test("pending", """mov eax,0x31; mov cr0,eax; mov word ptr [0x6100],0x37b
fldcw [0x6100]; fld1; fldz; .byte 0xde,0xf9""", "emms", 16,
     "fnstsw ax; and eax,0xb884; cmp eax,0xb084; jne bad")
test("split-load", "mov eax,0x5743; movd mm2,eax", "movq mm2,[0x6ffc]", 14,
     "movd edx,mm2; cmp edx,0x5743; jne bad", True)
test("alignment", """mov eax,0x30; ltr ax; mov eax,0x40011; mov cr0,eax
push 0x23; push 0x8000; push 0x40002; push 0x2b; push 0x4000; iretd""",
     "movq ss:[0x6ffd],mm2", 17, "nop")
# A low unpack at the page end reads only four bytes. The following
# quadword read at 4000h must fault, leaving the unpack result intact.
test("low-unpack", "pxor mm2,mm2; punpcklbw mm2,[0x6ffc]", "movq mm2,[0x6ffc]", 14,
     "movd edx,mm2; cmp edx,0x56007800; jne bad", True)
test("split-store", "pxor mm3,mm3", "movq [0x6ffc],mm3", 14, "nop", True)
# Restore MM3 after overwriting it. Its saved exponent is at 28+3*10+8.
# Require a new fault at 4000h so no failed comparison can pass this case.
test("restore", """fninit; fld1; fldz; fxch st(1); mov eax,0x13579bdf; movd mm3,eax
fnsave [0x6100]; pxor mm3,mm3; frstor [0x6100]; movd ebx,mm3; emms
fnstenv [0x6200]""", "ud2", 6, """cmp ebx,0x13579bdf; jne bad
cmp word ptr [0x6142],0xffff; jne bad; cmp word ptr [0x6208],0xffff; jne bad""")
test("operand-prefix", "nop", ".byte 0x66,0x0f,0x6f,0xc0", 6)
test("rep-prefix", "nop", ".byte 0xf3,0x0f,0x6f,0xc0", 6)
# A completed register result must stay speculative behind a pending
# unmasked x87 divide by zero. Neither the GPR nor TOP may change.
test("pending-movd", """mov eax,0x31; mov cr0,eax; mov word ptr [0x6100],0x37b
fldcw [0x6100]; fld1; fldz; .byte 0xde,0xf9; mov ebx,0x13579bdf""",
     "movd ebx,mm0", 16, """cmp ebx,0x13579bdf; jne bad
fnstsw ax; and eax,0xb884; cmp eax,0xb084; jne bad""")
# The taken branch waits for a load. Wrong-path EMMS must leave the
# live tag word intact. Read it before another MMX instruction resets it.
test("rename-redirect", """mov eax,0x12345678; movd mm2,eax
mov ecx,[0x6ffc]; test ecx,ecx; jnz keep; pxor mm2,mm2; emms
keep: fnstenv [0x6200]; movd ebx,mm2; emms""", "ud2", 6,
     """cmp ebx,0x12345678; jne bad; test word ptr [0x6204],0x3800; jnz bad
mov ax,[0x6208]; and ax,0x30; cmp ax,0x20; jne bad""")
