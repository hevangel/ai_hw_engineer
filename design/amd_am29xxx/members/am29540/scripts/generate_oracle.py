#!/usr/bin/env python3
"""Independent mathematical & lockstep oracle for AMD Am29540 FFT Address Sequencer."""

import argparse
import cmath
import math
import random
from pathlib import Path


def bitrev(x: int, w: int) -> int:
    r = 0
    for i in range(w):
        if (x >> i) & 1:
            r |= 1 << (w - 1 - i)
    return r


def digitrev4(x: int, w4: int) -> int:
    r = 0
    for i in range(w4):
        d = (x >> (2 * i)) & 3
        r |= d << (2 * (w4 - 1 - i))
    return r


def insert_bit(row: int, pos: int, q: int) -> int:
    lo_m = (1 << pos) - 1
    return ((row << 1) & ~((lo_m << 1) | 1)) | (q << pos) | (row & lo_m)


def insert_2bits(row: int, pos2: int, q: int) -> int:
    p2 = pos2 * 2
    lo_m = (1 << p2) - 1
    return ((row << 2) & ~((lo_m << 2) | 3)) | (q << p2) | (row & lo_m)


def bergland_t31_vec(w: int) -> list[int]:
    seq = [0]
    for s in range(2, w + 2):
        half = 1 << (s - 1)
        nxt = []
        for i, v in enumerate(seq):
            nxt.append(v)
            nxt.append(half // 2 if i == 0 else (half - v))
        seq = nxt
    return seq


def bergland_t31(w: int, idx: int) -> int:
    if w == 0 or idx == 0:
        return 0
    seen_one = False
    val = 0
    cur_w = 0
    lead_z = 0
    for b in range(w - 1, -1, -1):
        bit = (idx >> b) & 1
        if not seen_one:
            if bit:
                seen_one = True
                cur_w = 1
                val = 1
            else:
                lead_z += 1
        else:
            cur_w += 1
            if bit:
                val = (1 << cur_w) - val
    return val << lead_z


class Am29540Oracle:
    def __init__(self) -> None:
        self.tl_q = 0
        self.radix4_q = 0
        self.psd_q = 1
        self.dit_q = 0
        self.col_q = 0
        self.row_q = 0
        self.offset_q = 0
        self.rvi_sticky_q = 0

    def latch(
        self,
        tl_i: int,
        tsel_n: int,
        tstrb_n: int,
        r4_i: int,
        psd_i: int,
        dit_i: int,
        sel_n: int,
        strb_n: int,
    ) -> None:
        if tsel_n == 0 and tstrb_n == 0:
            self.tl_q = tl_i & 0xF
        if sel_n == 0 and strb_n == 0:
            self.radix4_q = r4_i & 1
            self.psd_q = psd_i & 1
            self.dit_q = dit_i & 1

    def _geom(self):
        m = self.tl_q + 1
        m4 = (m >> 1) if m >= 2 else 1
        eff_m = (2 * m4) if self.radix4_q else m
        last_col = (m4 - 1) if self.radix4_q else self.tl_q
        n_rows_full = (1 << (2 * m4 - 2)) if self.radix4_q else (1 << (m - 1))
        n_rows_m1 = n_rows_full - 1
        col_eff = min(self.col_q, last_col)
        row_eff = self.row_q & n_rows_m1
        return m, m4, eff_m, last_col, n_rows_full, n_rows_m1, col_eff, row_eff

    def eval_comb(self, as_i: int, oe_i: int) -> tuple[int, int, int, int, int]:
        m, m4, eff_m, last_col, n_rows_full, n_rows_m1, col_eff, row_eff = self._geom()
        as_is_rvi = 1 if ((as_i >> 2) == 3) else 0
        rvi_active = 1 if ((not self.radix4_q) and (self.rvi_sticky_q or as_is_rvi)) else 0

        # RVI computation
        rvi_c = col_eff if self.dit_q else (last_col - col_eff)
        if m <= 1:
            rvi_g_full = 1
            rvi_g_mask = 0
            rvi_g = 0
            rvi_p = 0
            rvi_knz = 0
            rvi_base = row_eff
            rvi_stride = 1
            rvi_k = 0
            rvi_next_row = 1
        elif rvi_c == 0:
            rvi_g_full = n_rows_full
            rvi_g_mask = n_rows_m1
            rvi_g = row_eff
            rvi_p = 0
            rvi_knz = 0
            rvi_base = row_eff
            rvi_stride = n_rows_full
            rvi_k = 0
            rvi_next_row = row_eff + 1
        else:
            rvi_g_bits = last_col - rvi_c
            rvi_g_full = 1 << rvi_g_bits
            rvi_g_mask = rvi_g_full - 1
            rvi_g = row_eff & rvi_g_mask
            rvi_p = row_eff >> rvi_g_bits
            rvi_base = rvi_g + (rvi_p << (m - rvi_c))
            rvi_stride = rvi_g_full
            if rvi_p < 2:
                rvi_knz = 0
                rvi_k = 0
                rvi_next_row = row_eff + 1
            else:
                rvi_knz = 1
                rvi_k = bergland_t31(rvi_c - 1, rvi_p >> 1) << rvi_g_bits
                rvi_next_row = row_eff + 1 + (rvi_g_full if rvi_g == rvi_g_mask else 0)

        if rvi_knz:
            rvi_addr_raw = (rvi_base + (as_i & 3) * rvi_stride) & 0xFFFF
        else:
            rvi_addr_raw = (rvi_base + (as_i & 1) * rvi_stride) & 0xFFFF

        data_mask = 0xFFFF if eff_m >= 16 else ((1 << eff_m) - 1)
        if not self.radix4_q:
            p_r2 = (last_col - col_eff) if self.psd_q else col_eff
            adr_raw = insert_bit(row_eff, p_r2, as_i & 1)
            alt_raw = row_eff | ((as_i & 1) << last_col)
        else:
            p_r4 = (last_col - col_eff) if self.psd_q else col_eff
            adr_raw = insert_2bits(row_eff, p_r4, as_i & 3)
            alt_raw = row_eff | ((as_i & 3) << (2 * last_col))

        adr_masked = (self.offset_q & ~data_mask) | (adr_raw & data_mask)
        alt_masked = (self.offset_q & ~data_mask) | (alt_raw & data_mask)
        rvi_masked = (self.offset_q & ~data_mask) | (rvi_addr_raw & data_mask)

        if not self.radix4_q:
            if rvi_active:
                k_r2 = rvi_k
            elif m > 1:
                if (self.dit_q, self.psd_q) == (0, 1):
                    k_r2 = (row_eff << col_eff) & n_rows_m1
                elif (self.dit_q, self.psd_q) == (0, 0):
                    k_r2 = bitrev(row_eff >> col_eff, last_col - col_eff) << col_eff
                elif (self.dit_q, self.psd_q) == (1, 0):
                    k_r2 = (row_eff & ((1 << col_eff) - 1)) << (last_col - col_eff)
                else:
                    k_r2 = bitrev(row_eff >> (last_col - col_eff), col_eff) << (last_col - col_eff)
            else:
                k_r2 = 0
            const1_raw = (k_r2 << (16 - m)) & 0x7FFF
            const_sel_raw = const1_raw
        else:
            if m4 > 1:
                if (self.dit_q, self.psd_q) == (0, 1):
                    k_r4 = (row_eff << (2 * col_eff)) & n_rows_m1
                elif (self.dit_q, self.psd_q) == (0, 0):
                    k_r4 = digitrev4(row_eff >> (2 * col_eff), (m4 - 1) - col_eff) << (2 * col_eff)
                elif (self.dit_q, self.psd_q) == (1, 0):
                    k_r4 = (row_eff & ((1 << (2 * col_eff)) - 1)) << (2 * (last_col - col_eff))
                else:
                    k_r4 = digitrev4(row_eff >> (2 * (last_col - col_eff)), col_eff) << (2 * (last_col - col_eff))
            else:
                k_r4 = 0
            const1_raw = (k_r4 << (16 - eff_m)) & 0xFFFF
            scale = {0: 1, 1: 2, 2: 3, 3: 1}[as_i & 3]
            const_sel_raw = ((scale * k_r4) << (16 - eff_m)) & 0xFFFF

        hi = (as_i >> 2) & 3
        if hi == 0:
            a_o = adr_masked
        elif hi == 1:
            a_o = alt_masked
        elif hi == 2:
            if (as_i & 3) == 3:
                a_o = (const1_raw & 0x8000) | ((~const1_raw) & 0x7FFF)
            else:
                a_o = const_sel_raw
        else:
            a_o = rvi_masked

        next_row = rvi_next_row if rvi_active else (row_eff + 1)
        row_at_last = 1 if next_row >= n_rows_full else 0
        a_oe_o = (~oe_i) & 1
        it_comp = row_at_last
        fft_comp = 1 if (row_at_last and col_eff == last_col) else 0
        even_odd = rvi_knz if as_is_rvi else (1 if (last_col & 1) == (col_eff & 1) else 0)
        return a_o, a_oe_o, it_comp, fft_comp, even_odd

    def step(self, cmd: int, as_i: int, a_in: int) -> None:
        _, _, _, last_col, n_rows_full, _, col_eff, row_eff = self._geom()
        as_is_rvi = 1 if ((as_i >> 2) == 3) else 0
        rvi_active = 1 if ((not self.radix4_q) and (self.rvi_sticky_q or as_is_rvi)) else 0

        if cmd == 0:  # HOLD
            return
        elif cmd == 1:  # RESET
            self.col_q = 0
            self.row_q = 0
            self.offset_q = 0
            self.rvi_sticky_q = 0
            return
        elif cmd == 2:  # RESET/LOAD
            self.col_q = 0
            self.row_q = 0
            self.offset_q = a_in & 0xFFFF
            self.rvi_sticky_q = 0
            return

        # COUNT
        if as_is_rvi and not self.radix4_q:
            self.rvi_sticky_q = 1
            rvi_active = 1

        if rvi_active:
            m = self.tl_q + 1
            rvi_c = col_eff if self.dit_q else (last_col - col_eff)
            if m <= 1 or rvi_c == 0:
                next_row = row_eff + 1
            else:
                g_bits = last_col - rvi_c
                g_full = 1 << g_bits
                g_mask = g_full - 1
                g = row_eff & g_mask
                p = row_eff >> g_bits
                next_row = row_eff + 1 + (g_full if (p >= 2 and g == g_mask) else 0)
        else:
            next_row = row_eff + 1

        if next_row >= n_rows_full:
            self.row_q = 0
            self.col_q = 0 if (col_eff == last_col) else (col_eff + 1)
        else:
            self.row_q = next_row & 0x7FFF


def check_table() -> None:
    # 1) Verify bergland_t31 hardware formulation against Table 3-1 recursion w=1..6
    for w in range(1, 7):
        ref = bergland_t31_vec(w)
        got = [bergland_t31(w, i) for i in range(1 << w)]
        assert ref == got, f"bergland_t31 mismatch at w={w}"

    # 2) Verify all Complex R2 modes (4 in-place + 2 non-in-place) via Am29540Oracle directly!
    dut = Am29540Oracle()
    for m in [2, 3, 4, 5]:
        N = 1 << m
        rng = random.Random(1000 + m)
        x = [complex(rng.uniform(-1, 1), rng.uniform(-1, 1)) for _ in range(N)]
        dft = [sum(x[n] * cmath.exp(-2j * cmath.pi * k * n / N) for n in range(N)) for k in range(N)]

        for dit, psd in [(0, 1), (0, 0), (1, 0), (1, 1)]:
            dut.latch(m - 1, 0, 0, 0, psd, dit, 0, 0)
            dut.step(1, 0, 0)
            buf = [x[bitrev(i, m)] for i in range(N)] if psd == 0 else x[:]
            while True:
                a0, _, _, _, _ = dut.eval_comb(0, 0)
                a1, _, _, _, _ = dut.eval_comb(1, 0)
                c1, _, _, fft_comp, _ = dut.eval_comb(8, 0)
                w = cmath.exp(-2j * cmath.pi * c1 / 65536.0)
                u, v = buf[a0], buf[a1]
                if dit == 0:
                    buf[a0] = u + v
                    buf[a1] = (u - v) * w
                else:
                    t = w * v
                    buf[a0] = u + t
                    buf[a1] = u - t
                dut.step(3, 0, 0)
                if fft_comp:
                    break
            out = [buf[bitrev(k, m)] for k in range(N)] if psd == 1 else buf
            err = max(abs(out[k] - dft[k]) for k in range(N))
            assert err < 1e-12, f"R2 in-place err={err} m={m} dit={dit} psd={psd}"

        # Non-in-place R2: DIF (dit=0, psd=1) and DIT (dit=1, psd=0)
        for dit, psd in [(0, 1), (1, 0)]:
            dut.latch(m - 1, 0, 0, 0, psd, dit, 0, 0)
            dut.step(1, 0, 0)
            src = x[:]
            dst = [0j] * N
            prev_eo = None
            while True:
                ra, rb = (0, 1) if dit == 0 else (4, 5)
                wa, wb = (4, 5) if dit == 0 else (0, 1)
                a0, _, _, _, eo = dut.eval_comb(ra, 0)
                a1, _, _, _, _ = dut.eval_comb(rb, 0)
                w0, _, _, _, _ = dut.eval_comb(wa, 0)
                w1, _, _, _, _ = dut.eval_comb(wb, 0)
                c1, _, it_comp, fft_comp, _ = dut.eval_comb(8, 0)
                if prev_eo is not None:
                    assert eo != prev_eo
                w = cmath.exp(-2j * cmath.pi * c1 / 65536.0)
                u, v = src[a0], src[a1]
                if dit == 0:
                    dst[w0] = u + v
                    dst[w1] = (u - v) * w
                else:
                    t = w * v
                    dst[w0] = u + t
                    dst[w1] = u - t
                if it_comp:
                    src = dst
                    dst = [0j] * N
                    prev_eo = eo
                dut.step(3, 0, 0)
                if fft_comp:
                    assert eo == 1
                    break
            err = max(abs(src[k] - dft[k]) for k in range(N))
            assert err < 1e-12, f"R2 non-in-place err={err} m={m} dit={dit}"

    # 3) Verify all Complex R4 modes (N = 4, 16, 64) via Am29540Oracle directly!
    for m4 in [1, 2, 3]:
        m = 2 * m4
        N = 1 << m
        rng = random.Random(2000 + m4)
        x = [complex(rng.uniform(-1, 1), rng.uniform(-1, 1)) for _ in range(N)]
        dft = [sum(x[n] * cmath.exp(-2j * cmath.pi * k * n / N) for n in range(N)) for k in range(N)]

        for dit, psd in [(0, 1), (0, 0), (1, 0), (1, 1)]:
            dut.latch(m - 1, 0, 0, 1, psd, dit, 0, 0)
            dut.step(1, 0, 0)
            buf = [x[digitrev4(i, m4)] for i in range(N)] if psd == 0 else x[:]
            while True:
                a = [dut.eval_comb(q, 0)[0] for q in range(4)]
                c = [dut.eval_comb(8 + q, 0)[0] for q in range(3)]
                _, _, _, fft_comp, _ = dut.eval_comb(0, 0)
                y0, y1, y2, y3 = buf[a[0]], buf[a[1]], buf[a[2]], buf[a[3]]
                w = [cmath.exp(-2j * cmath.pi * cv / 65536.0) for cv in c]
                if dit == 0:
                    t0, t1 = y0 + y2, y0 - y2
                    t2, t3 = y1 + y3, -1j * (y1 - y3)
                    buf[a[0]] = t0 + t2
                    buf[a[1]] = (t1 + t3) * w[0]
                    buf[a[2]] = (t0 - t2) * w[1]
                    buf[a[3]] = (t1 - t3) * w[2]
                else:
                    z0, z1, z2, z3 = y0, y1 * w[0], y2 * w[1], y3 * w[2]
                    t0, t1 = z0 + z2, z0 - z2
                    t2, t3 = z1 + z3, -1j * (z1 - z3)
                    buf[a[0]] = t0 + t2
                    buf[a[1]] = t1 + t3
                    buf[a[2]] = t0 - t2
                    buf[a[3]] = t1 - t3
                dut.step(3, 0, 0)
                if fft_comp:
                    break
            out = [buf[digitrev4(k, m4)] for k in range(N)] if psd == 1 else buf
            err = max(abs(out[k] - dft[k]) for k in range(N))
            assert err < 1e-12, f"R4 in-place err={err} m4={m4} dit={dit} psd={psd}"

        for dit, psd in [(0, 1), (1, 0)]:
            dut.latch(m - 1, 0, 0, 1, psd, dit, 0, 0)
            dut.step(1, 0, 0)
            src, dst = x[:], [0j] * N
            while True:
                ra = 0 if dit == 0 else 4
                wa = 4 if dit == 0 else 0
                a = [dut.eval_comb(ra + q, 0)[0] for q in range(4)]
                wo = [dut.eval_comb(wa + q, 0)[0] for q in range(4)]
                c = [dut.eval_comb(8 + q, 0)[0] for q in range(3)]
                _, _, it_comp, fft_comp, _ = dut.eval_comb(0, 0)
                y0, y1, y2, y3 = src[a[0]], src[a[1]], src[a[2]], src[a[3]]
                w = [cmath.exp(-2j * cmath.pi * cv / 65536.0) for cv in c]
                if dit == 0:
                    t0, t1 = y0 + y2, y0 - y2
                    t2, t3 = y1 + y3, -1j * (y1 - y3)
                    dst[wo[0]] = t0 + t2
                    dst[wo[1]] = (t1 + t3) * w[0]
                    dst[wo[2]] = (t0 - t2) * w[1]
                    dst[wo[3]] = (t1 - t3) * w[2]
                else:
                    z0, z1, z2, z3 = y0, y1 * w[0], y2 * w[1], y3 * w[2]
                    t0, t1 = z0 + z2, z0 - z2
                    t2, t3 = z1 + z3, -1j * (z1 - z3)
                    dst[wo[0]] = t0 + t2
                    dst[wo[1]] = t1 + t3
                    dst[wo[2]] = t0 - t2
                    dst[wo[3]] = t1 - t3
                if it_comp:
                    src, dst = dst, [0j] * N
                dut.step(3, 0, 0)
                if fft_comp:
                    break
            err = max(abs(src[k] - dft[k]) for k in range(N))
            assert err < 1e-12, f"R4 non-in-place err={err} m4={m4} dit={dit}"

    # 4) Verify Bergland RVI forward (DIT=1, PSD=1) & inverse (DIT=0, PSD=0)
    for m in [2, 3, 4, 5, 6]:
        N = 1 << m
        rng = random.Random(3000 + m)
        x = [rng.uniform(-1, 1) for _ in range(N)]
        dft = [sum(x[n] * cmath.exp(-2j * cmath.pi * k * n / N) for n in range(N)) for k in range(N)]

        dut.latch(m - 1, 0, 0, 0, 1, 1, 0, 0)
        dut.step(1, 0, 0)
        buf = x[:]
        while True:
            a0, _, _, _, knz = dut.eval_comb(12, 0)
            a1, _, _, _, _ = dut.eval_comb(13, 0)
            a2, _, _, _, _ = dut.eval_comb(14, 0)
            a3, _, _, _, _ = dut.eval_comb(15, 0)
            c1, _, _, fft_comp, _ = dut.eval_comb(8, 0)
            c_stg = dut.col_q
            g_bits = (m - 1 - c_stg)
            is_nyq_neg = (not knz) and (c_stg >= 1) and ((dut.row_q >> g_bits) == 1)
            if not knz:
                if is_nyq_neg:
                    buf[a1] = -buf[a1]
                else:
                    u, v = buf[a0], buf[a1]
                    buf[a0], buf[a1] = u + v, u - v
            else:
                ze = complex(buf[a0], buf[a2])
                zo = complex(buf[a1], buf[a3])
                t = cmath.exp(-2j * cmath.pi * c1 / 65536.0) * zo
                z0 = ze + t
                z1 = (ze - t).conjugate()
                buf[a0], buf[a1], buf[a2], buf[a3] = z0.real, z0.imag, z1.real, z1.imag
            dut.step(3, 12, 0)
            if fft_comp:
                break
        t31 = bergland_t31_vec(m - 1)
        expected = [dft[0].real, dft[N // 2].real]
        for fk in t31[1:]:
            expected.append(dft[fk].real)
            expected.append(dft[fk].imag)
        err_fwd = max(abs(buf[i] - expected[i]) for i in range(N))
        assert err_fwd < 1e-12, f"RVI forward err={err_fwd} m={m}"

        # Inverse DIF RVI
        dut.latch(m - 1, 0, 0, 0, 0, 0, 0, 0)
        dut.step(1, 0, 0)
        inv = buf[:]
        while True:
            a0, _, _, _, knz = dut.eval_comb(12, 0)
            a1, _, _, _, _ = dut.eval_comb(13, 0)
            a2, _, _, _, _ = dut.eval_comb(14, 0)
            a3, _, _, _, _ = dut.eval_comb(15, 0)
            c1, _, _, fft_comp, _ = dut.eval_comb(8, 0)
            c_stg = (m - 1) - dut.col_q
            g_bits = (m - 1 - c_stg)
            is_nyq_neg = (not knz) and (c_stg >= 1) and ((dut.row_q >> g_bits) == 1)
            if not knz:
                if is_nyq_neg:
                    inv[a0] *= 2.0
                    inv[a1] = -inv[a1] * 2.0
                else:
                    u, v = inv[a0], inv[a1]
                    inv[a0], inv[a1] = u + v, u - v
            else:
                z0 = complex(inv[a0], inv[a1])
                z1 = complex(inv[a2], inv[a3])
                ze = z0 + z1.conjugate()
                zo = (z0 - z1.conjugate()) * cmath.exp(+2j * cmath.pi * c1 / 65536.0)
                inv[a0], inv[a2], inv[a1], inv[a3] = ze.real, ze.imag, zo.real, zo.imag
            dut.step(3, 12, 0)
            if fft_comp:
                break
        inv = [v / N for v in inv]
        err_inv = max(abs(inv[i] - x[i]) for i in range(N))
        assert err_inv < 1e-12, f"RVI inverse err={err_inv} m={m}"

    # 5) Verify CONST1.S Hann window shading with simulated Am29528/29 2048-word -cos(a*pi/2048) table
    dut.latch(3, 0, 0, 0, 1, 0, 0, 0)  # N=16, R2 DIF PSD=1
    dut.step(1, 0, 0)
    for row in range(8):
        c_a, _, _, _, _ = dut.eval_comb(8, 0)   # CONST1 for A=row
        c_b, _, _, _, _ = dut.eval_comb(11, 0)  # CONST1.S for B=row+8
        ang_a = (c_a >> 4) & 0x7FF
        ang_b = (c_b >> 4) & 0x7FF
        neg_cos_a = -math.cos(ang_a * math.pi / 2048.0)
        neg_cos_b = -math.cos(ang_b * math.pi / 2048.0)
        w_a_got = 0.5 * (1.0 + neg_cos_a)
        w_b_got = 0.5 * (1.0 + neg_cos_b)
        w_a_ref = 0.5 * (1.0 - math.cos(2.0 * math.pi * row / 16.0))
        w_b_ref = 0.5 * (1.0 - math.cos(2.0 * math.pi * (row + 8) / 16.0))
        assert abs(w_a_got - w_a_ref) < 1e-12
        assert abs(w_b_got - w_b_ref) < 1e-3, f"Hann shading mismatch row={row}"
        dut.step(3, 0, 0)

    print("check_table PASS: R2/R4 (in-place & non-in-place), Bergland RVI (fwd/inv), and CONST1.S Hann shading verified.")


def emit_vectors(out_path: Path) -> None:
    dut = Am29540Oracle()
    rows = []

    def push(
        cmd: int,
        tl: int,
        tsel_n: int,
        tstrb_n: int,
        r4: int,
        psd: int,
        dit: int,
        sel_n: int,
        strb_n: int,
        as_i: int,
        oe_i: int,
        a_in: int,
    ) -> None:
        dut.latch(tl, tsel_n, tstrb_n, r4, psd, dit, sel_n, strb_n)
        exp_a, exp_oe, exp_it, exp_fft, exp_eo = dut.eval_comb(as_i, oe_i)
        rows.append(
            f"{cmd} {tl} {tsel_n} {tstrb_n} {r4} {psd} {dit} {sel_n} {strb_n} "
            f"{as_i} {oe_i} {a_in} {exp_a} {exp_oe} {exp_it} {exp_fft} {exp_eo}"
        )
        dut.step(cmd, as_i, a_in)

    # Directed 1: Latch transparency checks, RESET/LOAD with 0xABC0 offset on N=16, offset isolation on CONST
    push(1, 3, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0)
    for as_i in range(16):
        # Load 0xABC0 while OE=1 on RESET/LOAD
        push(2, 3, 1, 1, 0, 1, 0, 1, 1, as_i, 1, 0xABC0)
        # Try overwriting latches with only 1 strobe active -> must remain latched!
        push(0, 15, 0, 1, 1, 0, 1, 0, 1, as_i, 0, 0x1234)
        push(0, 15, 1, 0, 1, 0, 1, 1, 0, as_i, 0, 0x5678)

    # Directed 2: Exhaustive small transforms N=2, 4, 8, 16 across R2, R4, RVI + HOLD/OE checks
    for tl in [0, 1, 2, 3]:
        for r4, psd, dit in [(0, 1, 0), (0, 0, 0), (0, 0, 1), (0, 1, 1), (1, 1, 0), (1, 0, 1), (1, 0, 0)]:
            if r4 and (tl & 1) == 0 and tl > 0:
                continue
            push(2, tl, 0, 0, r4, psd, dit, 0, 0, 0, 0, 0xA500)
            steps = (1 << (tl + 1)) * 2 + 4
            for s in range(steps):
                for as_i in [0, 1, 2, 3, 4, 5, 8, 9, 10, 11]:
                    push(0, tl, 1, 1, r4, psd, dit, 1, 1, as_i, s & 1, 0)
                push(3, tl, 1, 1, r4, psd, dit, 1, 1, s & 1, 0, 0)

    # Directed 3: Bergland RVI exhaustive sweeps N=4, 8, 16, 32 (fwd DIT & inv DIF)
    for tl in [1, 2, 3, 4]:
        for psd, dit in [(1, 1), (0, 0)]:
            push(2, tl, 0, 0, 0, psd, dit, 0, 0, 12, 0, 0xF000)
            for s in range((1 << (tl + 1)) * 3):
                for as_i in [12, 13, 14, 15, 8, 11, 0]:
                    push(0, tl, 1, 1, 0, psd, dit, 1, 1, as_i, 0, 0)
                push(3, tl, 1, 1, 0, psd, dit, 1, 1, 12, 0, 0)

    # Directed 4: Large FFTs N=4096 (tl=11) & N=65536 (tl=15) across R2 & R4 edge wrapping
    for tl in [11, 15]:
        for r4, psd, dit in [(0, 1, 0), (0, 0, 1), (1, 1, 0), (1, 0, 0)]:
            push(2, tl, 0, 0, r4, psd, dit, 0, 0, 0, 0, 0xD000)
            for _ in range(128):
                for as_i in [0, 1, 4, 5, 8, 9, 10, 11]:
                    push(0, tl, 1, 1, r4, psd, dit, 1, 1, as_i, 0, 0)
                push(3, tl, 1, 1, r4, psd, dit, 1, 1, 8, 0, 0)

    # Random stress across all modes, TLs, strobes, OE, AS=0..15
    rng = random.Random(29540)
    for _ in range(4000):
        cmd = rng.choices([0, 1, 2, 3], weights=[2, 1, 1, 6])[0]
        tl = rng.randrange(16)
        tsel_n = rng.choices([0, 1], weights=[1, 6])[0]
        tstrb_n = rng.choices([0, 1], weights=[1, 6])[0]
        r4 = rng.randrange(2)
        psd = rng.randrange(2)
        dit = rng.randrange(2)
        sel_n = rng.choices([0, 1], weights=[1, 6])[0]
        strb_n = rng.choices([0, 1], weights=[1, 6])[0]
        as_i = rng.randrange(16)
        oe_i = rng.randrange(2)
        a_in = rng.randrange(65536)
        push(cmd, tl, tsel_n, tstrb_n, r4, psd, dit, sel_n, strb_n, as_i, oe_i, a_in)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(rows) + "\n")
    print(f"Wrote {len(rows)} lockstep vectors to {out_path}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check-table", action="store_true")
    parser.add_argument("--out", type=Path, default=Path("vectors.txt"))
    args = parser.parse_args()
    if args.check_table:
        check_table()
        return
    emit_vectors(args.out)


if __name__ == "__main__":
    main()
