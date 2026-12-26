"""Random instructions that the K6 executes from its microcode ROM."""
import capstone
import unicorn

from test_decode import modrm_tail

CF, PF, AF, ZF, SF, OF = 1, 4, 16, 64, 128, 0x800
FLAGS = CF | PF | AF | ZF | SF | OF
X = capstone.x86
STRINGS = set(range(0x6C, 0x70)) | set(range(0xA4, 0xA8)) | set(range(0xAA, 0xB0))


def undefined(ins, cl):
    """Flags that Intel's and AMD's manuals leave undefined after an instruction."""
    n, m = ins.id, ins.mnemonic.split()[-1]
    if m in ("mul", "imul"):
        return SF | ZF | AF | PF
    if m in ("div", "idiv"):
        return FLAGS
    if m in ("bt", "bts", "btr", "btc"):
        return OF | SF | AF | PF
    if m in ("bsf", "bsr"):
        return FLAGS & ~ZF
    if m in ("aam", "aad"):
        return OF | AF | CF
    if m in ("aaa", "aas"):
        return OF | SF | ZF | PF
    if m in ("daa", "das"):
        return OF
    if m in ("shl", "sal", "shr", "sar", "shld", "shrd", "rol", "ror", "rcl", "rcr"):
        last = ins.operands[-1]
        count = (last.imm if last.type == X.X86_OP_IMM else cl) & 31
        if len(ins.operands) == 1:
            count = 1
        size = ins.operands[0].size * 8
        out = OF if count > 1 else 0
        if m[:2] == "ro" or m[:2] == "rc":
            return out if count else 0
        if count:
            out |= AF
        if count > size or m in ("shl", "sal", "shr") and count >= size:
            out |= CF
        return out
    return 0


def repeats(ins):
    """A string instruction with REP. Capstone does not show F2h with all of them."""
    b = bytes(ins.bytes)
    n = next(i for i, x in enumerate(b) if x not in PREFIXES)
    return b[n] in STRINGS and bool(set(b[:n]) & {0xF2, 0xF3})


PREFIXES = {0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65, 0x66, 0x67, 0xF0, 0xF2, 0xF3}


def test_alias(code):
    """The place of the mod r/m byte of TEST with the other extension, /1. Unicorn does not know it."""
    n = next((i for i, x in enumerate(code) if x not in PREFIXES), 0)
    return n + 1 if code[n] in (0xF6, 0xF7) and code[n + 1] >> 3 & 7 == 1 else None


# Instructions that Capstone takes for reads
WRITES = {"rol", "ror", "rcl", "rcr", "shl", "sal", "shr", "sar", "cmpxchg", "cmpxchg8b", "insb", "insw", "insd"}


def writes(ins):
    return ins.mnemonic.split()[-1] in WRITES or ins.mnemonic[:3] == "set"


def correct(uc, ins, size, before, stack32, poke):
    """Where Unicorn is wrong: ENTER copies ESP to EBP with 32-bit operands, SP to BP with 16-bit
    operands (Intel's manual), whatever the size of the stack is. before: EBP. With nested frames
    that pointer is also in memory; poke(offset, byte) writes to the stack segment.
    RET takes its count as signed; it is not: see the rules ret.count.* of test_pins.py."""
    code = bytes(ins.bytes).lstrip(bytes(PREFIXES))
    if code[0] == 0xC2 and code[2] & 0x80 and stack32:
        esp = uc.reg_read(unicorn.x86_const.UC_X86_REG_ESP)
        uc.reg_write(unicorn.x86_const.UC_X86_REG_ESP, esp + 0x10000 & 0xFFFFFFFF)
    if ins.mnemonic == "enter" and (size == 4) != bool(stack32):
        now, sp = [uc.reg_read(r) for r in (unicorn.x86_const.UC_X86_REG_EBP, unicorn.x86_const.UC_X86_REG_ESP)]
        uc.reg_write(unicorn.x86_const.UC_X86_REG_EBP, (before if size == 2 else sp) & 0xFFFF0000 | now & 0xFFFF)
        level = ins.operands[1].imm & 31
        if size == 4 and level:
            for i in 2, 3:
                poke(((now - 4 * level) & 0xFFFF) + i, sp >> 8 * i & 255)


def invalid_ext(ins):
    """POP and MOV with another extension than 0, which Unicorn accepts."""
    b = bytes(ins.bytes).lstrip(bytes(PREFIXES))
    return b[0] in (0x8F, 0xC6, 0xC7) and b[1] >> 3 & 7


def not_yet(ins):
    """x87 and MMX come with milestone 6, these instructions of protected mode with 5b."""
    b = bytes(ins.bytes).lstrip(bytes(PREFIXES))
    if b[0] == 0x0F:
        return b[1] < 0x0A or 0x20 <= b[1] < 0x40 or 0x60 <= b[1] < 0x80 or b[1] >= 0xD0 or b[1] in (0xA1, 0xA9, 0xB2, 0xB4, 0xB5)
    return b[0] in (0x07, 0x17, 0x1F, 0x62, 0x63, 0x8C, 0x8E, 0x9A, 0x9C, 0x9D, 0xC4, 0xC5, 0xCA, 0xCB, 0xCC, 0xCD, 0xCE, 0xCF, 0xEA, 0xF1, 0xF4,
                    0xFA, 0xFB) or 0x6C <= b[0] < 0x70 or 0xD8 <= b[0] < 0xE0 or 0xE4 <= b[0] < 0xE8 or 0xEC <= b[0] < 0xF0 or \
        b[0] == 0xFF and b[1] >> 3 & 7 in (3, 5)


def below(ins, sp, mask):
    """Offsets below the stack pointer where a faulting ENTER, PUSHA or far CALL may have written (assumption A39)."""
    n = {"enter": 4 * 33, "pushal": 32, "pushaw": 16, "lcall": 8}.get(ins.mnemonic, 0) if ins else 0
    return [sp - i & mask for i in range(1, n + 1)]


def lock_neg(value, size):
    """Flags of a NEG with this result."""
    value &= (1 << 8 * size) - 1
    return CF * (value != 0) | PF * (bin(value & 255).count("1") % 2 == 0) | AF * (value & 15 != 0) | ZF * (value == 0) | \
        SF * (value >> 8 * size - 1) | OF * (value == 1 << 8 * size - 1)


def vague(ins, cl):
    """Results that the manuals leave undefined: SHLD and SHRD of 16 bits by more than 16, BSWAP of 16 bits."""
    if ins.mnemonic in ("shld", "shrd") and ins.operands[0].size == 2:
        last = ins.operands[2]
        return (last.imm if last.type == X.X86_OP_IMM else cl) & 31 > 16
    b = bytes(ins.bytes).lstrip(bytes(PREFIXES))
    return b[0] == 0x0F and b[1] & 0xF8 == 0xC8 and ins.operands[0].size == 2


def vector_instruction(rng, d, real):
    """One of those that need no preparation. real: real mode; the others run at CPL 0 to 3 as well."""
    pre = b""
    if rng.random() < 0.25:
        pre += b"\x66"
    if rng.random() < (0.06 if d else 0.1):
        pre += b"\x67"
    if rng.random() < 0.08:
        pre += bytes([rng.choice([0x26, 0x36, 0x3E, 0x64, 0x65])])
    pre = bytes(rng.sample(list(pre), len(pre)))
    a32, d32 = bool(d) ^ (0x67 in pre), bool(d) ^ (0x66 in pre)
    z = lambda: rng.randbytes(4 if d32 else 2)
    ib = lambda: rng.randbytes(1)

    def tail(ext=None, kind=None):
        """mod r/m byte and what follows; kind: "m" memory, "r" register"""
        kind = kind or rng.choice("mmr")
        m = rng.randrange(0xC0) if kind == "m" else rng.randrange(0xC0, 0x100)
        if a32 and m < 0x40 and rng.random() < 0.7:
            m = m & 0xC0 | 0x40 | m & 0x3F                      # small displacements reach the memory
        if ext is not None:
            m = m & 0xC7 | ext << 3
        return bytes([m]) + modrm_tail(rng, m, a32, True)

    lock = b"\xf0" if rng.random() < 0.3 else b""
    k = rng.randrange(34 if real else 26)
    if k == 0:                                                  # with LOCK
        body = b"\xf0" + bytes([rng.randrange(7) << 3 | rng.randrange(2)]) + tail(None, "m")
    elif k == 1:
        op = rng.choice([0x80, 0x81, 0x83] + [0x82] * (not d))
        body = b"\xf0" + bytes([op]) + tail(rng.randrange(7), "m") + (z() if op == 0x81 else ib())
    elif k == 2:
        body = lock + bytes([rng.choice([0xFE, 0xFF])]) + tail(rng.randrange(2), "m") if lock else \
            bytes([rng.choice([0xFE, 0xFF])]) + tail(rng.randrange(2), "r")
    elif k == 3:
        body = lock + bytes([rng.choice([0xF6, 0xF7])]) + tail(rng.choice([2, 3]), "m")
    elif k == 4:
        op = rng.choice([0xF6, 0xF7])
        body = bytes([op]) + tail(1) + (z() if op & 1 else ib())
    elif k == 5:
        body = rng.choice([b"\x84", b"\x85"]) + tail(None, "m")
    elif k == 6:
        op = bytes([rng.choice([0x86, 0x87])])
        body = lock + op + tail(None, "m") if lock else op + tail()
    elif k in (7, 8):
        op = rng.choice([0xF6, 0xF7])
        body = bytes([op]) + tail(rng.choice([4, 5]))
    elif k == 9:
        body = rng.choice([lambda: b"\x0f\xaf" + tail(), lambda: b"\x69" + tail() + z(), lambda: b"\x6b" + tail() + ib()])()
    elif k == 10:                                               # DIV, IDIV with a dividend that often fits
        op = rng.choice([0xF6, 0xF7])
        fit = b"" if rng.random() < 0.1 else rng.choice([b"\x66" * (d != d32) + b"\x99", b"\x31\xd2", b"\xb4\x01"]) \
            if op & 1 else b"\xb4" + bytes([rng.randrange(8)])
        return [fit, pre + bytes([op]) + tail(rng.choice([6, 7]))]
    elif k in (11, 12):
        op = rng.choice([0xC0, 0xC1, 0xD0, 0xD1, 0xD2, 0xD3])
        body = bytes([op]) + tail(rng.randrange(8)) + (bytes([rng.choice([rng.randrange(256), rng.randrange(18)])]) if op < 0xD0 else b"")
    elif k == 13:                                               # beyond 16 bits the result of the short form is undefined
        count = bytes([rng.randrange(256) if d32 else rng.randrange(17)])
        if rng.random() < 0.5:
            return [pre + b"\x0f" + rng.choice([b"\xa4", b"\xac"]) + tail() + count]
        return [b"\xb1" + count, pre + b"\x0f" + rng.choice([b"\xa5", b"\xad"]) + tail()]
    elif k in (14, 15):
        if rng.random() < 0.5:
            ext = rng.randrange(4, 8)
            body = (b"\x0f\xba" + tail(ext, "m") if ext > 4 and lock else b"\x0f\xba" + tail(ext)) + ib()
        else:
            op = rng.choice([0xA3, 0xAB, 0xB3, 0xBB])
            m = tail()
            body = b"\x0f" + bytes([op]) + m
        if lock and body[1] != 0xA3 and body[2] < 0xC0 and (body[1] != 0xBA or body[2] >> 3 & 7 > 4):
            body = lock + body
    elif k == 16:
        body = b"\x0f" + rng.choice([b"\xbc", b"\xbd"]) + tail()
    elif k == 17:
        body = bytes([0x0F, rng.randrange(0x90, 0xA0)]) + tail()
    elif k == 18:
        body = bytes([rng.choice([0x98, 0x99, 0x27, 0x2F, 0x37, 0x3F, 0x9F, 0x9E, 0xF5, 0xF8, 0xF9, 0xFC, 0xFD, 0xD7, 0x9B, 0xD6])])
    elif k == 19:
        body = rng.choice([b"\xd4", b"\xd5"]) + rng.choice([b"\x0a", b"\x0a", ib()])
        if body == b"\xd4\0":
            body = b"\xd4\x0a"
    elif k == 20:
        op = b"\x0f" + rng.choice([b"\xb0", b"\xb1", b"\xc0", b"\xc1"])
        body = lock + op + tail(None, "m") if lock else op + tail()
    elif k == 21:
        body = lock + b"\x0f\xc7" + tail(1, "m")
    elif k == 22:
        op = rng.choice(["0e", "16", "0fa0", "0fa8", "60", "60", "61", "61", "ff"])
        body = bytes.fromhex(op) + (tail(6, "r") if op == "ff" else b"")
    elif k == 23:
        body = b"\xc8" + rng.randrange(64).to_bytes(2, "little") + bytes([rng.choice([0, 0, 1, 2, 3, 5])])
    elif k == 24 or k == 25:                                    # strings
        op = rng.choice([0xA4, 0xA5, 0xAA, 0xAB, 0xAC, 0xAD, 0xA6, 0xA7, 0xAE, 0xAF] + [0x6C, 0x6D, 0x6E, 0x6F] * real)
        rep = rng.choice([b"\xf3", b"\xf3", b"\xf2", b""])
        out = [b"\x83\xe1\x3f"] if rng.random() < 0.1 else [b"\xb9" + rng.choice([0, 1, 2, 3, 7, 20]).to_bytes(4 if d else 2, "little")]
        if a32 and not d:                                       # ECX counts
            out += [b"\x66\x81\xe1\x1f\0\0\0"]
        return out + [bytes(rng.sample(list(pre + rep), len(pre + rep))) + bytes([op])]
    # ---- Real mode only, until the protected mode is there ----
    elif k == 26:
        body = bytes([0xE4 | rng.randrange(4) | 8 * rng.randrange(2)])
        body += ib() if body[0] & 8 == 0 else b""
    elif k == 27:
        body = b"\x0f\x01" + (tail(4) if rng.random() < 0.5 else tail(rng.randrange(2), "m"))
        if body[2] >= 0xC0:                                     # the upper half would be undefined
            pre = pre.replace(b"\x66", b"")
    elif k == 28:
        body = bytes([rng.choice([0xFA, 0xFB, 0x9C])])
    elif k == 29:
        body = b"\x8c" + tail(rng.randrange(6), "m")
    elif k == 30:                                               # BOUND within its limits, mostly
        return [pre + b"\x62" + tail(None, "m")] if rng.random() < 0.1 else [b"\x90"]
    elif k == 31:
        return [b"\x68" + (rng.getrandbits(16) & 0x7ED5).to_bytes(2, "little"), b"\x9d"]
    elif k == 32:
        return [b"\x66\x68" + (rng.getrandbits(32) & 0x257ED5).to_bytes(4, "little"), b"\x66\x9d"]
    else:
        body = b"\x0f\x20" + bytes([0xC0 | rng.randrange(8)])
        pre = b""
    return [pre + body]
