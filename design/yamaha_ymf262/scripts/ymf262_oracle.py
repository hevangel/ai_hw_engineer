#!/usr/bin/env python3
"""Clean-room independent reference model of Yamaha YMF262 (OPL3) + YAC512 stereo DAC."""

import math
import sys

LOGSIN_ROM = [
    int(round(-math.log2(math.sin((i + 0.5) * math.pi / 512.0)) * 256.0))
    for i in range(256)
]
EXP_ROM = [
    int(round((2.0 ** ((255 - i) / 256.0) - 1.0) * 1024.0))
    for i in range(256)
]
KSL_ROM = [0, 32, 40, 45, 48, 51, 53, 55, 56, 58, 59, 60, 61, 62, 63, 64]
MULT_HALF = [1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 20, 24, 24, 30, 30]
OP_OFF = {
    0x00: 0,  0x03: 1,  0x01: 2,  0x04: 3,  0x02: 4,  0x05: 5,
    0x08: 6,  0x0B: 7,  0x09: 8,  0x0C: 9,  0x0A: 10, 0x0D: 11,
    0x10: 12, 0x13: 13, 0x11: 14, 0x14: 15, 0x12: 16, 0x15: 17,
}
EG_REL, EG_ATK, EG_DEC, EG_SUS = 0, 1, 2, 3


def eg_inc_step(rate_hi: int, rate_lo: int, step: int) -> int:
    if rate_hi < 12:
        if rate_lo == 0: return 1 if (step & 1) else 0
        if rate_lo == 1: return 1 if ((step & 1) or step == 4) else 0
        if rate_lo == 2: return 1 if ((step & 1) or step in (2, 6)) else 0
        return 1 if step != 0 else 0
    if rate_hi == 12:
        if rate_lo == 0: return 1
        if rate_lo == 1: return 2 if step in (3, 7) else 1
        if rate_lo == 2: return 2 if (step & 1) else 1
        return 1 if step in (0, 4) else 2
    if rate_hi == 13:
        if rate_lo == 0: return 2
        if rate_lo == 1: return 4 if step in (3, 7) else 2
        if rate_lo == 2: return 4 if (step & 1) else 2
        return 2 if step in (0, 4) else 4
    if rate_hi == 14:
        if rate_lo == 0: return 4
        if rate_lo == 1: return 8 if step in (3, 7) else 4
        if rate_lo == 2: return 8 if (step & 1) else 4
        return 4 if step in (0, 4) else 8
    return 8


class YMF262Oracle:
    def __init__(self):
        self.wse = 0
        self.csm = 0
        self.note_sel = 0
        self.dam = 0
        self.dvb = 0
        self.ryt = 0
        self.rhythm = 0
        self.conn_sel = 0
        self.new = 0
        self.csm_active = 0
        self.eg_timer = 0
        self.am_sub = 0
        self.am_cnt = 0
        self.vib_sub = 0
        self.vib_cnt = 0
        self.lfsr = 1

        self.op_am = [0] * 36
        self.op_vib = [0] * 36
        self.op_egt = [0] * 36
        self.op_ksr = [0] * 36
        self.op_mult = [0] * 36
        self.op_ksl = [0] * 36
        self.op_tl = [0] * 36
        self.op_ar = [0] * 36
        self.op_dr = [0] * 36
        self.op_sl = [0] * 36
        self.op_rr = [0] * 36
        self.op_ws = [0] * 36

        self.ch_fnum = [0] * 18
        self.ch_block = [0] * 18
        self.ch_kon = [0] * 18
        self.ch_fb = [0] * 18
        self.ch_cnt = [0] * 18
        self.ch_pan = [3] * 18

        self.pg_phase = [0] * 36
        self.eg_state = [EG_REL] * 36
        self.eg_level = [511] * 36
        self.key_prev = [0] * 36
        self.op_prev1 = [0] * 18
        self.op_prev2 = [0] * 18
        self.op1_last = [0] * 18

    def write_reg(self, bank: int, addr: int, val: int):
        addr &= 0xFF
        val &= 0xFF
        if bank:
            if addr == 0x05:
                self.new = val & 1
                return
            if not self.new:
                return
            if addr == 0x04:
                self.conn_sel = val & 0x3F
                return
        else:
            if addr == 0x01:
                self.wse = (val >> 5) & 1
                return
            if addr == 0x08:
                self.csm = (val >> 7) & 1
                self.note_sel = (val >> 6) & 1
                return
            if addr == 0xBD:
                self.dam = (val >> 7) & 1
                self.dvb = (val >> 6) & 1
                self.ryt = (val >> 5) & 1
                self.rhythm = val & 0x1F
                return

        hi = addr & 0xE0
        off = addr & 0x1F
        s_off = 18 if (bank and self.new) else 0
        c_off = 9 if (bank and self.new) else 0
        if hi in (0x20, 0x40, 0x60, 0x80, 0xE0) and off in OP_OFF:
            s = OP_OFF[off] + s_off
            if hi == 0x20:
                self.op_am[s] = (val >> 7) & 1
                self.op_vib[s] = (val >> 6) & 1
                self.op_egt[s] = (val >> 5) & 1
                self.op_ksr[s] = (val >> 4) & 1
                self.op_mult[s] = val & 0xF
            elif hi == 0x40:
                self.op_ksl[s] = (val >> 6) & 3
                self.op_tl[s] = val & 0x3F
            elif hi == 0x60:
                self.op_ar[s] = (val >> 4) & 0xF
                self.op_dr[s] = val & 0xF
            elif hi == 0x80:
                self.op_sl[s] = (val >> 4) & 0xF
                self.op_rr[s] = val & 0xF
            elif hi == 0xE0:
                self.op_ws[s] = val & 7
        elif (addr & 0xF0) == 0xA0 and (addr & 0xF) < 9:
            ch = (addr & 0xF) + c_off
            self.ch_fnum[ch] = (self.ch_fnum[ch] & 0x300) | val
        elif (addr & 0xF0) == 0xB0 and (addr & 0xF) < 9:
            ch = (addr & 0xF) + c_off
            self.ch_kon[ch] = (val >> 5) & 1
            self.ch_block[ch] = (val >> 2) & 7
            self.ch_fnum[ch] = (self.ch_fnum[ch] & 0xFF) | ((val & 3) << 8)
        elif (addr & 0xF0) == 0xC0 and (addr & 0xF) < 9:
            ch = (addr & 0xF) + c_off
            self.ch_pan[ch] = (val >> 4) & 3
            self.ch_fb[ch] = (val >> 1) & 7
            self.ch_cnt[ch] = val & 1

    def step_sample(self):
        acc_l, acc_r = 0, 0
        pair_map_a = {0: (0, 3, 0), 1: (1, 4, 1), 2: (2, 5, 2), 9: (9, 12, 3), 10: (10, 13, 4), 11: (11, 14, 5)}
        pair_map_b = {3: (0, 3, 0), 4: (1, 4, 1), 5: (2, 5, 2), 12: (9, 12, 3), 13: (10, 13, 4), 14: (11, 14, 5)}

        for s in range(36):
            ch = s >> 1
            op = s & 1
            is_4a = False
            is_4b = False
            pa, pb = ch, ch
            if self.new:
                if ch in pair_map_a and ((self.conn_sel >> pair_map_a[ch][2]) & 1):
                    is_4a = True
                    pa, pb, _ = pair_map_a[ch]
                elif ch in pair_map_b and ((self.conn_sel >> pair_map_b[ch][2]) & 1):
                    is_4b = True
                    pa, pb, _ = pair_map_b[ch]
            freq_ch = pa if is_4b else ch
            cnt_a = self.ch_cnt[pa]
            cnt_b = self.ch_cnt[pb]

            if self.ryt and 6 <= ch <= 8:
                if s in (12, 13): cur_key = 1 if (self.ch_kon[6] or (self.rhythm & 0x10)) else 0
                elif s == 14: cur_key = 1 if (self.ch_kon[7] or (self.rhythm & 0x01)) else 0
                elif s == 15: cur_key = 1 if (self.ch_kon[7] or (self.rhythm & 0x08)) else 0
                elif s == 16: cur_key = 1 if (self.ch_kon[8] or (self.rhythm & 0x04)) else 0
                else: cur_key = 1 if (self.ch_kon[8] or (self.rhythm & 0x02)) else 0
            else:
                cur_key = 1 if (self.ch_kon[freq_ch] or self.csm_active) else 0

            key_rise = 1 if (cur_key and not self.key_prev[s]) else 0
            key_fall = 1 if ((not cur_key) and self.key_prev[s]) else 0

            fnum = self.ch_fnum[freq_ch]
            block = self.ch_block[freq_ch]
            v = self.vib_cnt & 3
            vdelta = 0 if v == 0 else ((fnum >> 7) if v == 2 else ((fnum >> 7) >> 1))
            if not self.dvb:
                vdelta >>= 1
            if self.op_vib[s]:
                fnum_vib = max(0, fnum - vdelta) if (self.vib_cnt & 4) else (fnum + vdelta)
            else:
                fnum_vib = fnum
            pg_base = ((fnum_vib << block) >> 1) & 0x7FFFF
            pg_inc = ((pg_base * MULT_HALF[self.op_mult[s]]) >> 1) & 0x7FFFF

            kcode = (block << 1) | ((fnum >> (8 if self.note_sel else 9)) & 1)
            rof = kcode if self.op_ksr[s] else (kcode >> 2)
            sl_thresh = 31 if self.op_sl[s] == 15 else self.op_sl[s]
            if key_rise: rate_sel = self.op_ar[s]
            elif key_fall: rate_sel = self.op_rr[s]
            else:
                st = self.eg_state[s]
                if st == EG_ATK: rate_sel = self.op_ar[s]
                elif st == EG_DEC: rate_sel = self.op_dr[s]
                elif st == EG_SUS: rate_sel = 0 if self.op_egt[s] else self.op_rr[s]
                else: rate_sel = self.op_rr[s]

            eff_rate = min(63, (rate_sel << 2) + rof)
            rate_hi, rate_lo = eff_rate >> 2, eff_rate & 3
            eg_shift = (12 - rate_hi) if rate_hi < 12 else 0
            eg_tick = (rate_sel != 0) and ((self.eg_timer & ((1 << eg_shift) - 1)) == 0)
            inc_val = eg_inc_step(rate_hi, rate_lo, (self.eg_timer >> eg_shift) & 7)

            eg_state_next = self.eg_state[s]
            eg_level_next = self.eg_level[s]
            if key_rise:
                if rate_sel != 0 and eff_rate >= 60:
                    eg_level_next, eg_state_next = 0, EG_DEC
                else:
                    eg_state_next = EG_ATK
            elif key_fall:
                eg_state_next = EG_REL
            else:
                if self.eg_state[s] == EG_ATK:
                    if self.eg_level[s] == 0:
                        eg_state_next = EG_DEC
                    elif eg_tick:
                        if eff_rate >= 60:
                            eg_level_next, eg_state_next = 0, EG_DEC
                        else:
                            nxt = self.eg_level[s] + ((-(self.eg_level[s] + 1) * inc_val) >> 3)
                            if nxt <= 0:
                                eg_level_next, eg_state_next = 0, EG_DEC
                            else:
                                eg_level_next = nxt
                elif self.eg_state[s] == EG_DEC:
                    if (self.eg_level[s] >> 4) >= sl_thresh:
                        eg_state_next = EG_SUS
                    elif eg_tick:
                        eg_level_next = min(511, self.eg_level[s] + inc_val)
                        if (eg_level_next >> 4) >= sl_thresh:
                            eg_state_next = EG_SUS
                elif self.eg_state[s] == EG_SUS:
                    if (not self.op_egt[s]) and eg_tick:
                        eg_level_next = min(511, self.eg_level[s] + inc_val)
                else:
                    if eg_tick:
                        eg_level_next = min(511, self.eg_level[s] + inc_val)

            ksl_diff = KSL_ROM[(fnum >> 6) & 0xF] - 8 * (7 - block)
            ksl_c = 0 if ksl_diff < 0 else ksl_diff
            km = self.op_ksl[s]
            ksl_atten = 0 if km == 0 else ((ksl_c << 1) if km == 1 else (ksl_c if km == 2 else (ksl_c << 2)))
            am_tri = (self.am_cnt >> 2) if self.am_cnt < 105 else ((209 - self.am_cnt) >> 2)
            am_atten = (am_tri if self.dam else (am_tri >> 2)) if self.op_am[s] else 0
            total_atten = (self.eg_level[s] << 3) + (self.op_tl[s] << 5) + (ksl_atten << 3) + (am_atten << 3)

            fb = self.ch_fb[ch]
            if is_4a:
                if op == 0: mod_in = 0 if fb == 0 else (((self.op_prev1[ch] + self.op_prev2[ch]) >> (9 - fb)) & 0x3FF)
                else: mod_in = (self.op_prev1[ch] >> 1) & 0x3FF if (not cnt_b) else 0
            elif is_4b:
                alg = (cnt_a << 1) | cnt_b
                if op == 0: mod_in = (self.op1_last[pa] >> 1) & 0x3FF if (alg != 2) else 0
                else: mod_in = (self.op_prev1[ch] >> 1) & 0x3FF if (alg != 3) else 0
            else:
                if op == 0: mod_in = 0 if fb == 0 else (((self.op_prev1[ch] + self.op_prev2[ch]) >> (9 - fb)) & 0x3FF)
                elif (not self.ch_cnt[ch]) and not (self.ryt and ch in (7, 8)): mod_in = (self.op_prev1[ch] >> 1) & 0x3FF
                else: mod_in = 0

            hh_p = (self.pg_phase[14] >> 9) & 0x3FF
            tc_p = (self.pg_phase[17] >> 9) & 0x3FF
            rm_bit = (((hh_p >> 2) ^ (hh_p >> 7)) | ((hh_p >> 3) | (tc_p >> 5)) | ((tc_p >> 3) ^ (tc_p >> 5))) & 1
            base_p = (self.pg_phase[s] >> 9) & 0x3FF
            if self.ryt and s == 14:
                eff_p = (0x2D0 if (self.lfsr & 1) else 0x234) if rm_bit else (0x0D0 if (self.lfsr & 1) else 0x034)
            elif self.ryt and s == 15:
                b8 = (hh_p >> 8) & 1
                eff_p = (b8 << 9) | ((b8 ^ (self.lfsr & 1)) << 8)
            elif self.ryt and s == 17:
                eff_p = 0x300 if rm_bit else 0x100
            else:
                eff_p = (base_p + mod_in) & 0x3FF

            ws_eff = self.op_ws[s] if self.new else ((self.op_ws[s] & 3) if self.wse else 0)
            if ws_eff == 0:
                wneg, wmute = (eff_p >> 9) & 1, 0
                wlog = LOGSIN_ROM[(~eff_p & 0xFF) if ((eff_p >> 8) & 1) else (eff_p & 0xFF)]
            elif ws_eff == 1:
                wneg, wmute = 0, (eff_p >> 9) & 1
                wlog = LOGSIN_ROM[(~eff_p & 0xFF) if ((eff_p >> 8) & 1) else (eff_p & 0xFF)]
            elif ws_eff == 2:
                wneg, wmute = 0, 0
                wlog = LOGSIN_ROM[(~eff_p & 0xFF) if ((eff_p >> 8) & 1) else (eff_p & 0xFF)]
            elif ws_eff == 3:
                wneg, wmute = 0, (eff_p >> 8) & 1
                wlog = LOGSIN_ROM[eff_p & 0xFF]
            elif ws_eff == 4:
                wneg, wmute = (eff_p >> 8) & 1, (eff_p >> 9) & 1
                idx = (((~eff_p & 0x7F) << 1) if ((eff_p >> 7) & 1) else ((eff_p & 0x7F) << 1))
                wlog = LOGSIN_ROM[idx]
            elif ws_eff == 5:
                wneg, wmute = 0, (eff_p >> 9) & 1
                idx = (((~eff_p & 0x7F) << 1) if ((eff_p >> 7) & 1) else ((eff_p & 0x7F) << 1))
                wlog = LOGSIN_ROM[idx]
            elif ws_eff == 6:
                wneg, wmute, wlog = (eff_p >> 9) & 1, 0, 0
            else:
                wneg, wmute = (eff_p >> 9) & 1, 0
                wlog = ((~eff_p & 0x1FF) << 3) if wneg else ((eff_p & 0x1FF) << 3)

            log_sum = total_atten + wlog
            if wmute or ((log_sum >> 8) >= 13):
                exp_s = 0
            else:
                exp_s = ((0x400 | EXP_ROM[log_sum & 0xFF]) << 1) >> (log_sum >> 8)
            op_out = -exp_s if wneg else exp_s

            audible = False
            if (not self.new) and ch >= 9:
                audible = False
            elif is_4a:
                alg = (cnt_a << 1) | cnt_b
                audible = (op == 0) if alg in (1, 3) else ((op == 1) if alg == 2 else False)
            elif is_4b:
                alg = (cnt_a << 1) | cnt_b
                audible = True if alg == 3 else (op == 1)
            elif self.ryt and 6 <= ch <= 8:
                audible = bool(self.ch_cnt[6]) if s == 12 else True
            else:
                audible = True if op == 1 else bool(self.ch_cnt[ch])

            if not self.new:
                rl, rr = True, True
            else:
                pan = self.ch_pan[pb] if is_4a else self.ch_pan[ch]
                rl, rr = bool(pan & 1), bool(pan & 2)

            if audible:
                val = (op_out << 1) if (self.ryt and 6 <= ch <= 8) else op_out
                if rl: acc_l += val
                if rr: acc_r += val

            self.eg_state[s] = eg_state_next
            self.eg_level[s] = eg_level_next
            self.key_prev[s] = cur_key
            self.pg_phase[s] = 0 if key_rise else ((self.pg_phase[s] + pg_inc) & 0x7FFFF)
            if op == 0:
                self.op_prev2[ch] = self.op_prev1[ch]
                self.op_prev1[ch] = op_out
            else:
                self.op1_last[ch] = op_out

            # LFSR advances twice per slot (sub_cnt 0 and 4)
            for _ in range(2):
                fb_b = ((self.lfsr >> 0) ^ (self.lfsr >> 14) ^ (self.lfsr >> 15) ^ (self.lfsr >> 22)) & 1
                self.lfsr = ((fb_b << 22) | (self.lfsr >> 1)) & 0x7FFFFF

        self.eg_timer = (self.eg_timer + 1) & 0xFFFFF
        if self.am_sub == 63:
            self.am_sub = 0
            self.am_cnt = 0 if self.am_cnt == 209 else (self.am_cnt + 1)
        else:
            self.am_sub += 1
        if self.vib_sub == 1023:
            self.vib_sub = 0
            self.vib_cnt = (self.vib_cnt + 1) & 7
        else:
            self.vib_sub += 1

        return max(-32768, min(32767, acc_l)), max(-32768, min(32767, acc_r))


def main():
    out_path = sys.argv[1]
    num_samples = int(sys.argv[2]) if len(sys.argv) > 2 else 1500
    oracle = YMF262Oracle()
    events = {
        # Enable OPL3 mode (0x105=1), enable 4-op on pair 0 (ch 0+3) and pair 3 (ch 9+12)
        0: [(1, 0x05, 0x01), (1, 0x04, 0x09)],
        # 4-op channel (0, 3) panned LEFT ONLY (CHA=1, CHB=0 -> 0x10), using WS 4, 5, 6, 7
        1: [
            (0, 0x20, 0x21), (0, 0x40, 0x10), (0, 0x60, 0xF2), (0, 0x80, 0x27), (0, 0xE0, 0x04),
            (0, 0x23, 0x22), (0, 0x43, 0x08), (0, 0x63, 0xF3), (0, 0x83, 0x17), (0, 0xE3, 0x05),
            (0, 0x28, 0x21), (0, 0x48, 0x08), (0, 0x68, 0xF2), (0, 0x88, 0x27), (0, 0xE8, 0x06),
            (0, 0x2B, 0x21), (0, 0x4B, 0x00), (0, 0x6B, 0xF2), (0, 0x8B, 0x17), (0, 0xEB, 0x07),
            (0, 0xC0, 0x16), (0, 0xC3, 0x10),  # Alg 00, FB=3, Left only
            (0, 0xA0, 0x98), (0, 0xB0, 0x31),
        ],
        # Bank 1 2-op channel 10 panned RIGHT ONLY (CHB=1 -> 0x20)
        200: [
            (1, 0x21, 0x21), (1, 0x41, 0x12), (1, 0x61, 0xF4), (1, 0x81, 0x25), (1, 0xE1, 0x06),
            (1, 0x24, 0x21), (1, 0x44, 0x00), (1, 0x64, 0xF3), (1, 0x84, 0x16), (1, 0xE4, 0x00),
            (1, 0xC1, 0x24), (1, 0xA1, 0x81), (1, 0xB1, 0x35),
        ],
        # Switch 4-op pair 0 through Algorithms 01, 10, 11 and add center Bank 1 4-op (9,12)
        500: [(0, 0xC0, 0x16), (0, 0xC3, 0x11)],
        750: [(0, 0xC0, 0x17), (0, 0xC3, 0x10)],
        1000: [(0, 0xC0, 0x17), (0, 0xC3, 0x11), (0, 0xBD, 0xE0)],
        # Drop back to OPL2 mode (NEW=0) -> stereo collapses to mono (L == R)
        1250: [(1, 0x05, 0x00)],
    }
    with open(out_path, "w", newline="\n") as f:
        for s in range(num_samples):
            if s in events:
                for bank, addr, val in events[s]:
                    oracle.write_reg(bank, addr, val)
                    f.write(f"W {s} {bank} {addr:02x} {val:02x}\n")
            l, r = oracle.step_sample()
            f.write(f"S {s} {l} {r}\n")


if __name__ == "__main__":
    main()
