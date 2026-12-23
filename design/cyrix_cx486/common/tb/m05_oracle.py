"""Reference model of the Cx486SLC/DLC configuration, A20 and cache rules.

Written from the data sheets (DLC 94076-01, SLC February 1992), not from the
RTL; assumptions K1-K3 and C1-C2 of the member specifications apply. It emits
one line per transaction with the expected bus behaviour and read data.
"""
import random
import sys

SLC = sys.argv[1] == 'slc'
SEED = int(sys.argv[2])
COUNT = int(sys.argv[3])
rng = random.Random(SEED)

memory = {}
ccr = {}
lines = {}          # (way, set) -> [tag, {byte offset: value}]
replace = [0] * 128
index, armed = 0, False


def reset_registers():
    for i in range(0xC0, 0xD0):
        ccr[i] = 0
    ccr[0xC6] = 0x0F


def writable(i):
    if i == 0xC0:
        return 0xFF
    if i == 0xC1:
        return 0x01
    low = [0xC5, 0xC6, 0xC8, 0xC9, 0xCB, 0xCC, 0xCE, 0xCF]
    high = [0xC4, 0xC7, 0xCA, 0xCD]
    return 0xFF if i in low or (i in high and not SLC) else 0x00


def read_byte(a):
    return memory.get(a, (a * 7 + (a >> 8) * 13 + 5) & 0xFF)


def non_cacheable(a, real):
    c0 = ccr[0xC0]
    if c0 & 1 and (a >> 16) & 15 == 0 and (real or not SLC):
        return True
    if c0 & 2 and 0xA0000 <= a <= 0xFFFFF:
        return True
    for base_index in (0xC4, 0xC7, 0xCA, 0xCD):
        code = ccr[base_index + 2] & 15
        if code == 0:
            continue
        if code == 15:
            return True
        size = 4096 << (code - 1)
        start = (ccr[base_index] << 24) | (ccr[base_index + 1] << 16) | \
                ((ccr[base_index + 2] >> 4) << 12)
        probe = a
        if SLC:
            start &= 0xFFFFFF
            probe &= 0xFFFFFF
        if probe // size == start // size:
            return True
    return False


def ways(a):
    """(set, tag, candidate ways) for a doubleword."""
    s, tag = (a >> 2) & 127, a >> 9
    if ccr[0xC0] & 0x40:
        return s, tag, [(a >> 9) & 1]
    return s, tag, [0, 1]


def find(a):
    s, tag, candidates = ways(a)
    for w in candidates:
        line = lines.get((w, s))
        if line and line[1] and line[0] == tag:
            return w, s, line
    return None


def fill(a, offsets):
    """Allocate or merge the given byte offsets from memory."""
    found = find(a)
    if found:
        w, s, line = found
    else:
        s, tag, candidates = ways(a)
        empty = [w for w in candidates if not lines.get((w, s), [0, {}])[1]]
        w = empty[0] if empty else (candidates[0] if len(candidates) == 1 else replace[s])
        line = lines[(w, s)] = [tag, {}]
    for k in offsets:
        line[1][k] = read_byte((a & ~3) + k)
    replace[s] = 1 - w


def emit(*fields):
    print(' '.join(f'{f:x}' for f in fields))


reset_registers()
# Addresses that collide in both organizations, plus the NC windows.
pool = [0x2000, 0x2004, 0x2200, 0x2400, 0x2600, 0x2800, 0x3000, 0x0800, 0xA0000,
        0x102000, 0x12200, 0x3FFC]
ken_enabled_pins = 0
for _ in range(COUNT):
    a20m_n = int(rng.random() > 0.2)
    ken_n = int(rng.random() < 0.3)
    flush_n = int(rng.random() > 0.04)
    cd = int(rng.random() < 0.1)
    paging = int(rng.random() < 0.15)
    real = int(rng.random() > 0.3)
    lock = int(rng.random() < 0.05)
    pins = a20m_n | ken_n << 1 | flush_n << 2 | cd << 3 | paging << 4 | real << 5 | lock << 6
    # FLUSH# is a level: while it is low the cache stays empty.
    flushing = not flush_n and bool(ccr[0xC0] & 0x10)
    if flushing:
        lines.clear()
        replace = [0] * 128
    kind = rng.choices(['read', 'write', 'config', 'dma'], [55, 20, 18, 7])[0]
    if kind == 'config':
        what = rng.random()
        if what < 0.5:                                  # select an index
            value = rng.choice([0xC0, 0xC0, 0xC0, 0xC1, 0xC4, 0xC5, 0xC6, 0xC8, 0xC9, 0x20])
            external = not 0xC0 <= value <= 0xCF
            index, armed = value, not external
            emit(0, 0x22, 1, 1, value, pins, int(external), 0)
        else:
            we = int(rng.random() < 0.75)
            value = 0
            if index == 0xC0:
                value = rng.randrange(256)
            elif index in (0xC6, 0xC9):
                value = rng.choice([0x00, 0x21, 0x31, 0x33, 0x0F if rng.random() < 0.2 else 0x00])
            elif index == 0xC8:
                value = rng.choice([0x00, 0x10])
            external = not armed
            expected = 0x5A if external else ccr.get(index, 0)
            if armed and we:
                before = ccr[0xC0] & 0x40
                ccr[index] = value & writable(index)
                if ccr[0xC0] & 0x40 != before or (not flush_n and ccr[0xC0] & 0x10):
                    lines.clear()
                    replace = [0] * 128
            armed = False
            emit(0, 0x23, 1, we, value, pins, int(external), 0 if we else expected)
        continue
    size = rng.choice([1, 2, 4, 4])
    addr = rng.choice(pool) + rng.randrange(4)
    if kind == 'dma':
        value = rng.randrange(1 << 32)
        for k in range(4):
            memory[(addr & ~3) + k] = (value >> (8 * k)) & 0xFF
        emit(1, addr & ~3, 4, 0, value, pins, 0, 0)
        continue
    phys = addr
    if ccr[0xC0] & 4 and not a20m_n and not paging:
        phys &= ~(1 << 20)
    offset = phys & 3
    crossing = offset + size > 4
    cached = not lock and not crossing and not non_cacheable(phys, real)
    if kind == 'write':
        value = rng.randrange(1 << (8 * size))
        for k in range(size):
            memory[phys + k] = (value >> (8 * k)) & 0xFF
        if crossing:
            for target in (phys, phys + 4):
                found = find(target)
                if found:
                    found[2][1].clear()
        else:
            found = find(phys)
            if found:
                for k in range(size):
                    found[2][1][offset + k] = (value >> (8 * k)) & 0xFF
                replace[found[1]] = 1 - found[0]
        emit(0, addr, size, 1, value, pins, 1, 0)
        continue
    found = find(phys) if cached else None
    needed = range(offset, offset + size)
    if found and all(k in found[2][1] for k in needed):
        data = sum(found[2][1][offset + k] << (8 * k) for k in range(size))
        replace[found[1]] = 1 - found[0]
        emit(0, addr, size, 0, 0, pins, 0, data)
        continue
    data = sum(read_byte(phys + k) << (8 * k) for k in range(size))
    if cached and not cd and not flushing:
        if ccr[0xC0] & 8:               # KEN enabled: the pin decides
            if not ken_n:
                if SLC:
                    words = {k // 2 for k in needed}
                    fill(phys, [k for w in words for k in (2 * w, 2 * w + 1)])
                else:
                    fill(phys, range(4))
        else:
            fill(phys, needed)
    emit(0, addr, size, 0, 0, pins, 1, data)
