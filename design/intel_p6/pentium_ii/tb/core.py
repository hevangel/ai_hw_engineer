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


def run(name, source, seed=423, require_pair=False):
    rng = random.Random(seed)
    image = bytearray(0x20000)
    code = bytes(ks.asm(source + "; hlt", 0x3000)[0])
    assert len(code) < 0x4000
    image[0x3000:0x3000+len(code)] = code
    image[0x8000:0xa000] = rng.randbytes(0x2000)
    if name == "memory-alias":
        struct.pack_into("<I", image, 0x9000, 0xb000)
    struct.pack_into("<II", image, 0xffe0, 0x3000, 32)
    path = out / (name + ".bin")
    path.write_bytes(image)
    cmd = [sys.argv[1], "-r", str(seed), "-expect-hlt", hex(0x3000+len(code)-1), str(path)]
    if require_pair:
        result = subprocess.run(cmd, text=True, stdout=subprocess.PIPE)
        print(result.stdout, end="", flush=True)
        result.check_returncode()
        if "Dual MMX issue clocks:" not in result.stdout:
            raise AssertionError(f"{name} never issued two MMX operations in one clock")
    else:
        subprocess.run(cmd, check=True)


# The two halves of each pair are independent. Successive pairs
# consume renamed results before the final stores expose every lane.
pairs = [f"movd mm{i},eax" for i in range(8)]
for i in range(64):
    pairs += [f"paddd mm{i%4},mm{(i+1)%4}", f"pxor mm{4+i%4},mm{4+(i+1)%4}"]
pairs += [f"movq [{0xb000+i*8}],mm{i}" for i in range(8)]
run("parallel", ";".join(["mov eax,0x12345678", *pairs, "emms"]), require_pair=True)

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

# Carry live aliases across several ROB wraps, including RAW, WAW,
# GPR interlocks, reverse MOVQ, full-width shifts and self operations.
for seed in (11, 29, 71):
    rng = random.Random(seed)
    seq = [f"movq mm{i},[{0x8000+8*i}]" for i in range(8)]
    for i in range(256):
        d, s = rng.randrange(8), rng.randrange(8)
        seq.append(f"{rng.choice(ops)} mm{d},mm{s}")
        if i % 8 == 7:
            seq += [f"movd eax,mm{d}", "add eax,0x12345", f"movd mm{s},eax",
                    f".byte 0x0f,0x7f,{0xc0+8*s+d}", f"movq [{0xb000+i*8}],mm{d}"]
    seq += [f"movq [{0xc000+8*i}],mm{i}" for i in range(8)]
    run(f"rename-{seed}", ";".join(seq+["emms"]), seed, require_pair=True)

# Wait for a cold load before resolving the branch. Younger writes
# and EMMS must disappear along with the wrong path.
run("load-redirect", """mov eax,0x3456789a; movd mm0,eax; movd mm1,eax
mov ecx,[0x9000]; test ecx,ecx; jnz skip; pxor mm0,mm0; paddd mm1,mm0; emms
skip: movd eax,mm0; movd edx,mm1; emms; fld1; fstp qword ptr [0xb000]""")

# The older store address waits on a cold pointer. A younger load
# of the same bytes must forward, wait, or replay before consumption.
run("memory-alias", """movq mm1,[0x8040]; movq mm0,[0xb000]
mov eax,[0x9000]; movq [eax],mm1; movq mm2,[0xb000]
paddb mm2,[0xb000]; movq [0xb040],mm2; emms""")
run("memory-redirect", """movq mm0,[0x8000]; mov ecx,[0x9000]
test ecx,ecx; jnz keep; movq [0xb000],mm0; pxor mm0,[0x8080]
keep: movq [0xb020],mm0; emms""")
