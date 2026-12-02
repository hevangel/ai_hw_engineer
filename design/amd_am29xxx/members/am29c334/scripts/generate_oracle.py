#!/usr/bin/env python3
"""External Am29C334 functional interpreter; no RTL parsing or DUT logic.

Behavior source: AMD Am29C334 Preliminary datasheet (Pub #08786 Rev. B,
Dec 1987, 1988 Data Book pages 2-76..2-93).
Models both:
- PIPE = 1: Non-Pipelined flow-through / latch mode (BD003022, WF023320-40).
- PIPE = 0: Pipelined CLKA/CLKB rising-edge mode with per-byte A->A, B->A,
  B->B, A->B forwarding comparators (BD007021, WF023310, page 2-84).
"""
import argparse
import itertools
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class _Rng:
    """Deterministic xorshift32 stimulus."""
    def __init__(self, seed):
        self.s = (seed & 0xFFFFFFFF) or 0x29C3341987

    def randrange(self, n):
        s = self.s
        s ^= (s << 13) & 0xFFFFFFFF
        s ^= s >> 17
        s ^= (s << 5) & 0xFFFFFFFF
        self.s = s
        return s % n


class Model:
    def __init__(self):
        # Non-pipelined (PIPE=1) sparse byte-lane memory + latches
        self.np_cells = {}
        self.ya_latch = 0
        self.yb_latch = 0
        # Pipelined (PIPE=0) dual-clock LVT memory + output registers
        self.pa_l = [None] * 64
        self.pa_h = [None] * 64
        self.pb_l = [None] * 64
        self.pb_h = [None] * 64
        self.lvt_a_l = [0] * 64
        self.lvt_a_h = [0] * 64
        self.lvt_b_l = [0] * 64
        self.lvt_b_h = [0] * 64
        self.ya_pipe = None
        self.yb_pipe = None
        self.prev_clka = 0
        self.prev_clkb = 0

    def np_read(self, addr):
        c = self.np_cells.get(addr)
        if c is None or c[0] is None or c[1] is None:
            return None
        return (c[1] << 9) | c[0]

    def p_read_l(self, addr):
        return self.pa_l[addr] if (self.lvt_a_l[addr] ^ self.lvt_b_l[addr]) else self.pb_l[addr]

    def p_read_h(self, addr):
        return self.pa_h[addr] if (self.lvt_a_h[addr] ^ self.lvt_b_h[addr]) else self.pb_h[addr]

    def step(self, ara, awa, arb, awb, da, db, bits):
        lea = bits & 1
        leb = (bits >> 1) & 1
        weac = (bits >> 4) & 1
        weal = (bits >> 5) & 1
        weah = (bits >> 6) & 1
        webc = (bits >> 7) & 1
        webl = (bits >> 8) & 1
        webh = (bits >> 9) & 1
        pipe_n = (bits >> 10) & 1

        if pipe_n:
            self.prev_clka = weac
            self.prev_clkb = webc
            rama = ara if weac else awa
            ramb = arb if webc else awb
            same_cell = (not weac) and (not webc) and (awa == awb)
            if not weac:
                c = self.np_cells.setdefault(awa, [None, None])
                if not weal:
                    c[0] = da & 0x1FF
                if not weah:
                    c[1] = (da >> 9) & 0x1FF
            if not webc:
                c = self.np_cells.setdefault(awb, [None, None])
                if not webl and not (same_cell and not weal):
                    c[0] = db & 0x1FF
                if not webh and not (same_cell and not weah):
                    c[1] = (db >> 9) & 0x1FF
            if lea:
                v = self.np_read(rama)
                if v is not None:
                    self.ya_latch = v
            if leb:
                v = self.np_read(ramb)
                if v is not None:
                    self.yb_latch = v
            return {
                'ya': self.ya_latch,
                'yb': self.yb_latch,
                'ya_ok': self.np_read(rama) is not None,
                'yb_ok': self.np_read(ramb) is not None,
            }

        # PIPE = 0: Pipelined Mode (CLKA = weac rising, CLKB = webc rising)
        rise_a = (self.prev_clka == 0) and (weac == 1)
        rise_b = (self.prev_clkb == 0) and (webc == 1)
        self.prev_clka = weac
        self.prev_clkb = webc

        # Pre-edge read + per-byte forwarding evaluation
        next_ya = self.ya_pipe
        next_yb = self.yb_pipe
        if rise_a:
            mux_a_l = (da & 0x1FF) if (not weal and awa == ara) else (
                      (db & 0x1FF) if (not webl and awb == ara) else self.p_read_l(ara))
            mux_a_h = ((da >> 9) & 0x1FF) if (not weah and awa == ara) else (
                      ((db >> 9) & 0x1FF) if (not webh and awb == ara) else self.p_read_h(ara))
            if mux_a_l is not None and mux_a_h is not None:
                next_ya = (mux_a_h << 9) | mux_a_l
            else:
                next_ya = None
        if rise_b:
            mux_b_l = (db & 0x1FF) if (not webl and awb == arb) else (
                      (da & 0x1FF) if (not weal and awa == arb) else self.p_read_l(arb))
            mux_b_h = ((db >> 9) & 0x1FF) if (not webh and awb == arb) else (
                      ((da >> 9) & 0x1FF) if (not weah and awa == arb) else self.p_read_h(arb))
            if mux_b_l is not None and mux_b_h is not None:
                next_yb = (mux_b_h << 9) | mux_b_l
            else:
                next_yb = None

        # Post-edge LVT array commits (sampled concurrently at pre-edge)
        cur_a_l, cur_a_h = list(self.lvt_a_l), list(self.lvt_a_h)
        cur_b_l, cur_b_h = list(self.lvt_b_l), list(self.lvt_b_h)
        if rise_a:
            if not weal:
                self.pa_l[awa] = da & 0x1FF
                self.lvt_a_l[awa] = 1 - cur_b_l[awa]
            if not weah:
                self.pa_h[awa] = (da >> 9) & 0x1FF
                self.lvt_a_h[awa] = 1 - cur_b_h[awa]
        if rise_b:
            if not webl:
                self.pb_l[awb] = db & 0x1FF
                self.lvt_b_l[awb] = cur_a_l[awb]
            if not webh:
                self.pb_h[awb] = (db >> 9) & 0x1FF
                self.lvt_b_h[awb] = cur_a_h[awb]

        self.ya_pipe = next_ya
        self.yb_pipe = next_yb
        return {
            'ya': self.ya_pipe if self.ya_pipe is not None else 0,
            'yb': self.yb_pipe if self.yb_pipe is not None else 0,
            'ya_ok': self.ya_pipe is not None,
            'yb_ok': self.yb_pipe is not None,
        }


def pack_bits(*, lea=1, leb=1, oea_n=0, oeb_n=0,
              weac=1, weal=1, weah=1, webc=1, webl=1, webh=1, pipe_n=1):
    return (lea | (leb << 1) | (oea_n << 2) | (oeb_n << 3) |
            (weac << 4) | (weal << 5) | (weah << 6) |
            (webc << 7) | (webl << 8) | (webh << 9) | (pipe_n << 10))


def check_table():
    m = Model()
    # 1. Non-pipelined (PIPE=1): transparency, byte write, latch hold
    m.step(3, 3, 4, 4, 0x15555, 0x2AAAA,
           pack_bits(weac=0, weal=0, weah=0, webc=0, webl=0, webh=0, pipe_n=1))
    res = m.step(3, 0, 4, 0, 0, 0, pack_bits(weac=1, webc=1, pipe_n=1))
    assert res['ya'] == 0x15555 and res['yb'] == 0x2AAAA
    # Latch hold while RAM changes via low-byte write on port A
    m.step(3, 3, 4, 4, 0x000AA, 0, pack_bits(lea=0, weac=0, weal=0, weah=1, pipe_n=1))
    res = m.step(3, 0, 4, 0, 0, 0, pack_bits(lea=0, weac=1, pipe_n=1))
    assert res['ya'] == 0x15555  # held old value
    res = m.step(3, 0, 4, 0, 0, 0, pack_bits(lea=1, weac=1, pipe_n=1))
    assert res['ya'] == ((0x15555 & ~0x1FF) | 0x0AA)  # updated low byte only

    # 2. Pipelined (PIPE=0): preload cell 5 & 6, test RMW + all 4 forwarding paths + LEA=0
    def p_tick(ara=0, awa=0, arb=0, awb=0, da=0, db=0,
               weal=1, weah=1, webl=1, webh=1, lea=0, leb=0):
        m.step(ara, awa, arb, awb, da, db,
               pack_bits(lea=lea, leb=leb, weac=0, weal=weal, weah=weah,
                         webc=0, webl=webl, webh=webh, pipe_n=0))
        return m.step(ara, awa, arb, awb, da, db,
                      pack_bits(lea=lea, leb=leb, weac=1, weal=weal, weah=weah,
                                webc=1, webl=webl, webh=webh, pipe_n=0))

    p_tick(awa=5, da=0x11222, weal=0, weah=0, ara=5)  # A->A full forward on init write
    assert m.ya_pipe == 0x11222
    p_tick(awa=6, awb=7, da=0x30040, db=0x05506, weal=0, weah=0, webl=0, webh=0, ara=7, arb=6)
    # Verify B->A and A->B simultaneous full forward even with lea=0, leb=0!
    assert m.ya_pipe == 0x05506 and m.yb_pipe == 0x30040
    # Partial low-byte A->A + high-byte B->A mix on cell 5 (currently 0x11222):
    # A writes low byte 0x1CC, B writes high byte 0x0DD, A reads cell 5, B reads cell 5
    p_tick(awa=5, awb=5, da=0x3FFCC, db=0x1BB00, weal=0, weah=1, webl=1, webh=0, ara=5, arb=5)
    # Check both bytes forwarded cleanly!
    # Low byte came from A (0x1CC), high byte came from B (0xBB -> (0x1BB00>>9)=0xDD)
    assert m.ya_pipe == ((0x0DD << 9) | 0x1CC)
    assert m.yb_pipe == ((0x0DD << 9) | 0x1CC)
    # Next cycle NO write: RAM holds merged byte result
    p_tick(ara=5, arb=5)
    assert m.ya_pipe == ((0x0DD << 9) | 0x1CC) and m.yb_pipe == ((0x0DD << 9) | 0x1CC)

    # 3. Staggered CLKA/CLKB test: A writes cell 9 cleanly, then B-only reads cell 9
    m.step(0, 9, 0, 0, 0x2468A, 0, pack_bits(weac=0, weal=0, weah=0, webc=0, pipe_n=0))
    m.step(0, 9, 0, 0, 0x2468A, 0, pack_bits(weac=1, weal=0, weah=0, webc=0, pipe_n=0))
    m.step(0, 0, 9, 0, 0, 0, pack_bits(weac=0, webc=0, pipe_n=0))
    res = m.step(0, 0, 9, 0, 0, 0, pack_bits(weac=0, webc=1, pipe_n=0))
    assert res['yb'] == 0x2468A


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('out', nargs='?')
    parser.add_argument('--check-table', action='store_true')
    args = parser.parse_args()
    check_table()
    if args.check_table:
        print('check-table: all non-pipelined and pipelined+forwarding rules match')
        return

    rng = _Rng(0x29C3341987)
    model = Model()
    lines = []
    count = 0

    def emit(ara, awa, arb, awb, da, db, bits):
        nonlocal count
        count += 1
        res = model.step(ara, awa, arb, awb, da, db, bits)
        valid = (1 if res['ya_ok'] else 0) | (2 if res['yb_ok'] else 0)
        lines.append(' '.join(format(v, 'x') for v in
            [ara, awa, arb, awb, da, db, bits, res['ya'], res['yb'], valid]))

    # =========================================================================
    # Phase 1: PIPE = 1 (Non-pipelined backwards compatibility, ~27k drives)
    # =========================================================================
    for i in range(64):
        model.np_cells[i] = [0x100 + i, 0x0A0 + i]

    def read_np(cell, bside):
        bits = pack_bits(lea=1, leb=1, oea_n=(1 if bside else 0),
                         oeb_n=(0 if bside else 1), weac=1, webc=1, pipe_n=1)
        emit(cell, 0, cell, 0, 0, 0, bits)

    addr_corners = [0, 1, 31, 32, 62, 63]
    for awa, weac, weal, weah, lea, oea_n in itertools.product(
            addr_corners, (0, 1), (0, 1), (0, 1), (0, 1), (0, 1)):
        bits = pack_bits(lea=lea, leb=1, oea_n=oea_n, oeb_n=0,
                         weac=weac, weal=weal, weah=weah, pipe_n=1)
        emit(rng.randrange(64), awa, rng.randrange(64), rng.randrange(64),
             rng.randrange(1 << 18), rng.randrange(1 << 18), bits)
        if count % 8 == 0:
            read_np(awa, False)

    for awa, awb, same in itertools.product(addr_corners[:3], addr_corners[:3], (0, 1)):
        awb_eff = awa if same else awb
        for weal, weah, webl, webh in itertools.product((0, 1), repeat=4):
            bits = pack_bits(lea=1, leb=1, weac=0, weal=weal, weah=weah,
                             webc=0, webl=webl, webh=webh, pipe_n=1)
            emit(awa, awa, awb, awb_eff, rng.randrange(1 << 18),
                 rng.randrange(1 << 18), bits)
        read_np(awa, False)
        read_np(awb_eff, True)

    for _ in range(15000):
        emit(rng.randrange(64), rng.randrange(64), rng.randrange(64),
             rng.randrange(64), rng.randrange(1 << 18), rng.randrange(1 << 18),
             (1 << 10) | rng.randrange(1 << 10))
        if count % 4 == 0:
            read_np(rng.randrange(64), rng.randrange(2))

    # =========================================================================
    # Phase 2: PIPE = 0 (Pipelined clocked + forwarding + staggered CLKA/CLKB)
    # =========================================================================
    def pipe_cycle(ara=0, awa=0, arb=0, awb=0, da=0, db=0,
                   weal=1, weah=1, webl=1, webh=1,
                   lea=0, leb=0, oea_n=0, oeb_n=0, tick_a=True, tick_b=True):
        # Clock low setup phase
        emit(ara, awa, arb, awb, da, db,
             pack_bits(lea=lea, leb=leb, oea_n=oea_n, oeb_n=oeb_n,
                       weac=0, weal=weal, weah=weah,
                       webc=0, webl=webl, webh=webh, pipe_n=0))
        # Clock rising edge (independent or simultaneous)
        emit(ara, awa, arb, awb, da, db,
             pack_bits(lea=lea, leb=leb, oea_n=oea_n, oeb_n=oeb_n,
                       weac=(1 if tick_a else 0), weal=weal, weah=weah,
                       webc=(1 if tick_b else 0), webl=webl, webh=webh, pipe_n=0))

    # Initialize all 64 cells in PIPE=0 RAM + both YA/YB registers
    for i in range(64):
        val = (((0x140 + i) & 0x1FF) << 9) | ((0x020 + i) & 0x1FF)
        pipe_cycle(ara=i, awa=i, arb=i, da=val, weal=0, weah=0, lea=i & 1, leb=i & 1)

    # Directed forwarding matrix over corners: A->A, B->A, B->B, A->B & byte subsets
    for a in [0, 1, 31, 63]:
        for b in [0, 31, 62, 63]:
            for weal, weah, webl, webh in itertools.product((0, 1), repeat=4):
                da = rng.randrange(1 << 18)
                db = rng.randrange(1 << 18)
                pipe_cycle(ara=a, awa=a, arb=b, awb=b, da=da, db=db,
                           weal=weal, weah=weah, webl=webl, webh=webh,
                           lea=0, leb=0)
                pipe_cycle(ara=b, awa=a, arb=a, awb=b, da=da, db=db,
                           weal=weal, weah=weah, webl=webl, webh=webh,
                           lea=1, leb=1)
                # Readback without write
                pipe_cycle(ara=a, arb=b)

    # Mixed staggered clock cycles (CLKA-only write -> CLKB-only read and vice versa)
    for i in range(64):
        da = rng.randrange(1 << 18)
        db = rng.randrange(1 << 18)
        pipe_cycle(ara=i, awa=i, da=da, weal=0, weah=0, tick_a=True, tick_b=False)
        pipe_cycle(arb=i, tick_a=False, tick_b=True)
        pipe_cycle(arb=(63 - i), awb=(63 - i), db=db, webl=0, webh=0, tick_a=False, tick_b=True)
        pipe_cycle(ara=(63 - i), tick_a=True, tick_b=False)

    # Random PIPE=0 exploration (simultaneous and single-clock, OE & LE flips)
    for _ in range(8000):
        tick_mode = rng.randrange(4)
        ta = tick_mode in (0, 1, 2)
        tb = tick_mode in (0, 2, 3)
        pipe_cycle(
            ara=rng.randrange(64), awa=rng.randrange(64),
            arb=rng.randrange(64), awb=rng.randrange(64),
            da=rng.randrange(1 << 18), db=rng.randrange(1 << 18),
            weal=rng.randrange(2), weah=rng.randrange(2),
            webl=rng.randrange(2), webh=rng.randrange(2),
            lea=rng.randrange(2), leb=rng.randrange(2),
            oea_n=rng.randrange(2), oeb_n=rng.randrange(2),
            tick_a=ta, tick_b=tb,
        )

    out_path = Path(args.out) if args.out else (ROOT / 'work' / 'sim' / 'vectors.txt')
    out_path = out_path.resolve()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(''.join(line + '\n' for line in lines))
    print(f'Am29C334 functional oracle: {count} independent drive cases')


if __name__ == '__main__':
    main()
