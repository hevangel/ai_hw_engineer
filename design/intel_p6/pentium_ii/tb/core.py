"""Execute actual MMX instructions through P6 fetch, retirement and memory."""
import random
import struct
import subprocess
import sys
from pathlib import Path

from keystone import Ks, KS_ARCH_X86, KS_MODE_32

ks = Ks(KS_ARCH_X86, KS_MODE_32)
out = Path("work/p2-images")
out.mkdir(parents=True, exist_ok=True)


def run(name, source, seed=423):
    rng = random.Random(seed)
    image = bytearray(0x20000)
    code = bytes(ks.asm(source + "; hlt", 0x3000)[0])
    assert len(code) < 0x4000
    image[0x3000:0x3000+len(code)] = code
    image[0x8000:0xa000] = rng.randbytes(0x2000)
    struct.pack_into("<II", image, 0xffe0, 0x3000, 32)
    path = out / (name + ".bin")
    path.write_bytes(image)
    subprocess.run([sys.argv[1], "-r", str(seed), "-expect-hlt",
                    hex(0x3000+len(code)-1), str(path)], check=True)


run("moves", """mov eax,0x807f0134; movd mm2,eax; movq mm7,mm2; movd ebx,mm7
movq qword ptr [0xb01f],mm7; movd mm3,dword ptr [0xb01f]
movd dword ptr [0xb033],mm3; movq mm0,qword ptr [0xb01f]
movd edx,mm0; emms""")
run("indexed", """mov esi,0x8001; mov ecx,7; movq mm5,[esi+ecx*4+2]
punpcklbw mm5,[esi+ecx*4+5]; movq [esi+ecx*8+0x3000],mm5
movq mm4,[0x8ffd]; paddsw mm4,mm5; movq [0xbffd],mm4; emms""")
run("x87", """fninit; fld1; fldz; movq mm3,mm7; movq [0xb010],mm3
emms; fld1; fld1; faddp; fstp qword ptr [0xb020]; fnstsw ax""")
ops = """punpcklbw punpcklwd punpckldq packsswb pcmpgtb pcmpgtw pcmpgtd
packuswb punpckhbw punpckhwd punpckhdq packssdw pcmpeqb pcmpeqw pcmpeqd
psrlw psrld psrlq pmullw psubusb psubusw pand paddusb paddusw pandn
psraw psrad pmulhw psubsb psubsw por paddsb paddsw pxor psllw pslld psllq
pmaddwd psubb psubw psubd paddb paddw paddd""".split()
assert len(set(ops)) == 44
for seed in range(423, 431):
    seq = []
    for i, op in enumerate(ops):
        d, s = (i+seed)%8, (i+seed+3)%8
        addr = 0x8000 + 32*i + seed%8
        seq.extend([f"movq mm{d},[{addr}]", f"movq mm{s},[{addr+8}]",
                    f"{op} mm{d},mm{s}", f"movq [{0xb000+16*i}],mm{d}",
                    f"{op} mm{d},[{addr+16}]", f"movq [{0xb008+16*i}],mm{d}"])
    run(f"packed-{seed}", ";".join(seq+["emms"]), seed)

seq = []
for op in "psllw pslld psllq psrlw psrld psrlq psraw psrad".split():
    for count in (0, 1, 15, 16, 31, 32, 63, 64, 128, 255):
        seq.extend(["movq mm6,[0x8081]", f"{op} mm6,{count}",
                    f"movq [{0xb000+len(seq)*8}],mm6"])
run("shifts", ";".join(seq+["emms"]))

# Cross a wrong-path MMX operation and verify the physical map after FXCH.
run("redirect", """fninit; fld1; fldz; fxch st(1); movq mm4,mm7
mov eax,1; test eax,eax; jnz skip; pxor mm4,mm4
skip: movq [0xb000],mm4; emms; fld1; fstp dword ptr [0xb020]""")
# Address-size override in a 32-bit segment. BX+SI wraps to 8002h.
run("address16", """mov ebx,0xfffffff0; mov esi,0x8012
.byte 0x67,0x0f,0x6f,0x00; movq [0xb020],mm0; emms""")
