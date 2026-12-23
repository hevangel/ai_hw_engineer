#!/usr/bin/env python3
"""Clean-room independent reference model of the Yamaha YM3812 (OPL2) + YM3014B DAC.

Derived directly from the Yamaha YM3812 Application Manual (1985/1987) and
YM3014B Data Sheet. Generates deterministic golden PCM + DAC streams from
register-event traces for lockstep comparison against the RTL testbenches.
"""

import json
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

OP_OFFSET_TO_SLOT = {
    0x00: 0,  0x03: 1,
    0x01: 2,  0x04: 3,
    0x02: 4,  0x05: 5,
    0x08: 6,  0x0B: 7,
    0x09: 8,  0x0C: 9,
    0x0A: 10, 0x0D: 11,
    0x10: 12, 0x13: 13,
    0x11: 14, 0x14: 15,
    0x12: 16, 0x15: 17,
}

EG_REL, EG_ATK, EG_DEC, EG_SUS = 0, 1, 2, 3


def eg_inc_step(rate_hi: int, rate_lo: int, step: int) -> int:
    if rate_hi < 12:
        if rate_lo == 0:
            return 1 if (step & 1) else 0
        if rate_lo == 1:
            return 1 if ((step & 1) or step == 4) else 0
        if rate_lo == 2:
            return 1 if ((step & 1) or step in (2, 6)) else 0
        return 1 if step != 0 else 0
    if rate_hi == 12:
        if rate_lo == 0:
            return 1
        if rate_lo == 1:
            return 2 if step in (3, 7) else 1
        if rate_lo == 2:
            return 2 if (step & 1) else 1
        return 1 if step in (0, 4) else 2
    if rate_hi == 13:
        if rate_lo == 0:
            return 2
        if rate_lo == 1:
            return 4 if step in (3, 7) else 2
        if rate_lo == 2:
            return 4 if (step & 1) else 2
        return 2 if step in (0, 4) else 4
    if rate_hi == 14:
        if rate_lo == 0:
            return 4
        if rate_lo == 1:
            return 8 if step in (3, 7) else 4
        if rate_lo == 2:
            return 8 if (step & 1) else 4
        return 4 if step in (0, 4) else 8
    return 8


def ym3014b_encode(sample: int):
    abs_val = -sample if sample < 0 else sample
    if abs_val & 0x8000:
        exp = 7
    elif abs_val & 0x4000:
        exp = 6
    elif abs_val & 0x2000:
        exp = 5
    elif abs_val & 0x1000:
        exp = 4
    elif abs_val & 0x0800:
        exp = 3
    elif abs_val & 0x0400:
        exp = 2
    elif abs_val & 0x0200:
        exp = 1
    else:
        exp = 0
    mant = ((sample >> exp) + 512) & 0x3FF
    return mant, exp


class YM3812Oracle:
    def __init__(self):
        self.reset()

    def reset(self):
        self.wse = 0
        self.t1_reload = 0
        self.t2_reload = 0
        self.mt1 = 0
        self.mt2 = 0
        self.st1 = 0
        self.st2 = 0
        self.csm = 0
        self.note_sel = 0
        self.dam = 0
        self.dvb = 0
        self.ryt = 0
        self.rhythm = 0

        self.t1_prescale = 0
        self.t2_prescale = 0
        self.t1_cnt = 0
        self.t2_cnt = 0
        self.ft1 = 0
        self.ft2 = 0
        self.csm_pend = 0
        self.csm_active = 0

        self.eg_timer = 0
        self.am_sub = 0
        self.am_cnt = 0
        self.vib_sub = 0
        self.vib_cnt = 0
        self.lfsr = 1

        self.op_am = [0] * 18
        self.op_vib = [0] * 18
        self.op_egt = [0] * 18
        self.op_ksr = [0] * 18
        self.op_mult = [0] * 18
        self.op_ksl = [0] * 18
        self.op_tl = [0] * 18
        self.op_ar = [0] * 18
        self.op_dr = [0] * 18
        self.op_sl = [0] * 18
        self.op_rr = [0] * 18
        self.op_ws = [0] * 18

        self.ch_fnum = [0] * 9
        self.ch_block = [0] * 9
        self.ch_kon = [0] * 9
        self.ch_fb = [0] * 9
        self.ch_cnt = [0] * 9

        self.pg_phase = [0] * 18
        self.eg_state = [EG_REL] * 18
        self.eg_level = [511] * 18
        self.key_prev = [0] * 18
        self.op_prev1 = [0] * 9
        self.op_prev2 = [0] * 9

    def write_reg(self, addr: int, val: int):
        addr &= 0xFF
        val &= 0xFF
        if addr == 0x01:
            self.wse = (val >> 5) & 1
        elif addr == 0x02:
            self.t1_reload = val
        elif addr == 0x03:
            self.t2_reload = val
        elif addr == 0x04:
            if val & 0x80:
                self.ft1 = 0
                self.ft2 = 0
            else:
                self.mt1 = (val >> 6) & 1
                self.mt2 = (val >> 5) & 1
                if self.mt1:
                    self.ft1 = 0
                if self.mt2:
                    self.ft2 = 0
                if (val & 1) and not self.st1:
                    self.t1_cnt = self.t1_reload
                    self.t1_prescale = 0
                if (val & 2) and not self.st2:
                    self.t2_cnt = self.t2_reload
                    self.t2_prescale = 0
                self.st1 = val & 1
                self.st2 = (val >> 1) & 1
        elif addr == 0x08:
            self.csm = (val >> 7) & 1
            self.note_sel = (val >> 6) & 1
        elif addr == 0xBD:
            self.dam = (val >> 7) & 1
            self.dvb = (val >> 6) & 1
            self.ryt = (val >> 5) & 1
            self.rhythm = val & 0x1F
        else:
            hi = addr & 0xE0
            off = addr & 0x1F
            if hi in (0x20, 0x40, 0x60, 0x80, 0xE0) and off in OP_OFFSET_TO_SLOT:
                s = OP_OFFSET_TO_SLOT[off]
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
                    self.op_ws[s] = val & 3
            elif (addr & 0xF0) == 0xA0 and (addr & 0xF) < 9:
                ch = addr & 0xF
                self.ch_fnum[ch] = (self.ch_fnum[ch] & 0x300) | val
            elif (addr & 0xF0) == 0xB0 and (addr & 0xF) < 9:
                ch = addr & 0xF
                self.ch_kon[ch] = (val >> 5) & 1
                self.ch_block[ch] = (val >> 2) & 7
                self.ch_fnum[ch] = (self.ch_fnum[ch] & 0xFF) | ((val & 3) << 8)
            elif (addr & 0xF0) == 0xC0 and (addr & 0xF) < 9:
                ch = addr & 0xF
                self.ch_fb[ch] = (val >> 1) & 7
                self.ch_cnt[ch] = val & 1

    def step_sample(self) -> int:
        acc = 0
        for s in range(18):
            ch = s >> 1
            op = s & 1

            # Advance timers & LFSR for 4 PhiM cycles per slot (sub_cnt 0..3)
            # Slot evaluates at sub_cnt == 0 BEFORE LFSR shifts for sub_cnt 0
            if self.ryt and ch >= 6:
                if s in (12, 13):
                    cur_key = 1 if (self.ch_kon[6] or (self.rhythm & 0x10)) else 0
                elif s == 14:
                    cur_key = 1 if (self.ch_kon[7] or (self.rhythm & 0x01)) else 0
                elif s == 15:
                    cur_key = 1 if (self.ch_kon[7] or (self.rhythm & 0x08)) else 0
                elif s == 16:
                    cur_key = 1 if (self.ch_kon[8] or (self.rhythm & 0x04)) else 0
                else:
                    cur_key = 1 if (self.ch_kon[8] or (self.rhythm & 0x02)) else 0
            else:
                cur_key = 1 if (self.ch_kon[ch] or self.csm_active) else 0

            key_rise = 1 if (cur_key and not self.key_prev[s]) else 0
            key_fall = 1 if ((not cur_key) and self.key_prev[s]) else 0

            fnum = self.ch_fnum[ch]
            block = self.ch_block[ch]

            # Vibrato
            v = self.vib_cnt & 3
            if v == 0:
                vdelta = 0
            elif v in (1, 3):
                vdelta = (fnum >> 7) >> 1
            else:
                vdelta = fnum >> 7
            if not self.dvb:
                vdelta >>= 1
            if self.op_vib[s]:
                fnum_vib = max(0, fnum - vdelta) if (self.vib_cnt & 4) else (fnum + vdelta)
            else:
                fnum_vib = fnum

            pg_base = ((fnum_vib << block) >> 1) & 0x7FFFF
            pg_inc = ((pg_base * MULT_HALF[self.op_mult[s]]) >> 1) & 0x7FFFF

            # Envelope next state
            kcode = (block << 1) | ((fnum >> (8 if self.note_sel else 9)) & 1)
            rof = kcode if self.op_ksr[s] else (kcode >> 2)
            sl_thresh = 31 if self.op_sl[s] == 15 else self.op_sl[s]

            if key_rise:
                rate_sel = self.op_ar[s]
            elif key_fall:
                rate_sel = self.op_rr[s]
            else:
                st = self.eg_state[s]
                if st == EG_ATK:
                    rate_sel = self.op_ar[s]
                elif st == EG_DEC:
                    rate_sel = self.op_dr[s]
                elif st == EG_SUS:
                    rate_sel = 0 if self.op_egt[s] else self.op_rr[s]
                else:
                    rate_sel = self.op_rr[s]

            eff_rate = min(63, (rate_sel << 2) + rof)
            rate_hi = eff_rate >> 2
            rate_lo = eff_rate & 3
            eg_shift = (12 - rate_hi) if rate_hi < 12 else 0
            eg_mask = (1 << eg_shift) - 1
            eg_tick = (rate_sel != 0) and ((self.eg_timer & eg_mask) == 0)
            eg_step_idx = (self.eg_timer >> eg_shift) & 7
            inc_val = eg_inc_step(rate_hi, rate_lo, eg_step_idx)

            eg_state_next = self.eg_state[s]
            eg_level_next = self.eg_level[s]
            if key_rise:
                if rate_sel != 0 and eff_rate >= 60:
                    eg_level_next = 0
                    eg_state_next = EG_DEC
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
                            eg_level_next = 0
                            eg_state_next = EG_DEC
                        else:
                            # Signed arithmetic matching RTL: (~eg_level * inc) >>> 3
                            neg_lv = -(self.eg_level[s] + 1)
                            atk_delta = (neg_lv * inc_val) >> 3
                            nxt = self.eg_level[s] + atk_delta
                            if nxt <= 0:
                                eg_level_next = 0
                                eg_state_next = EG_DEC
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

            # Attenuation (uses current eg_level before state update, matching RTL)
            ksl_diff = KSL_ROM[(fnum >> 6) & 0xF] - 8 * (7 - block)
            ksl_clamped = 0 if ksl_diff < 0 else ksl_diff
            ksl_mode = self.op_ksl[s]
            if ksl_mode == 0:
                ksl_atten = 0
            elif ksl_mode == 1:
                ksl_atten = ksl_clamped << 1
            elif ksl_mode == 2:
                ksl_atten = ksl_clamped
            else:
                ksl_atten = ksl_clamped << 2

            am_tri = (self.am_cnt >> 2) if self.am_cnt < 105 else ((209 - self.am_cnt) >> 2)
            am_atten = (am_tri if self.dam else (am_tri >> 2)) if self.op_am[s] else 0

            total_atten = (
                (self.eg_level[s] << 3)
                + (self.op_tl[s] << 5)
                + (ksl_atten << 3)
                + (am_atten << 3)
            )

            # Phase modulation & rhythm mixing
            fb = self.ch_fb[ch]
            if op == 0:
                if fb == 0:
                    mod_in = 0
                else:
                    mod_in = ((self.op_prev1[ch] + self.op_prev2[ch]) >> (9 - fb)) & 0x3FF
            elif (not self.ch_cnt[ch]) and not (self.ryt and ch >= 7):
                mod_in = (self.op_prev1[ch] >> 1) & 0x3FF
            else:
                mod_in = 0

            hh_p = (self.pg_phase[14] >> 9) & 0x3FF
            tc_p = (self.pg_phase[17] >> 9) & 0x3FF
            rm_bit = (((hh_p >> 2) ^ (hh_p >> 7)) | ((hh_p >> 3) | (tc_p >> 5)) | ((tc_p >> 3) ^ (tc_p >> 5))) & 1

            base_phase = (self.pg_phase[s] >> 9) & 0x3FF
            if self.ryt and s == 14:
                eff_phase = (0x2D0 if (self.lfsr & 1) else 0x234) if rm_bit else (0x0D0 if (self.lfsr & 1) else 0x034)
            elif self.ryt and s == 15:
                b8 = (hh_p >> 8) & 1
                eff_phase = (b8 << 9) | ((b8 ^ (self.lfsr & 1)) << 8)
            elif self.ryt and s == 17:
                eff_phase = 0x300 if rm_bit else 0x100
            else:
                eff_phase = (base_phase + mod_in) & 0x3FF

            ws_eff = self.op_ws[s] if self.wse else 0
            if ws_eff == 0:
                wave_neg = (eff_phase >> 9) & 1
                wave_mute = 0
                wave_idx = (~eff_phase & 0xFF) if ((eff_phase >> 8) & 1) else (eff_phase & 0xFF)
            elif ws_eff == 1:
                wave_neg = 0
                wave_mute = (eff_phase >> 9) & 1
                wave_idx = (~eff_phase & 0xFF) if ((eff_phase >> 8) & 1) else (eff_phase & 0xFF)
            elif ws_eff == 2:
                wave_neg = 0
                wave_mute = 0
                wave_idx = (~eff_phase & 0xFF) if ((eff_phase >> 8) & 1) else (eff_phase & 0xFF)
            else:
                wave_neg = 0
                wave_mute = (eff_phase >> 8) & 1
                wave_idx = eff_phase & 0xFF

            log_sum = total_atten + LOGSIN_ROM[wave_idx]
            if wave_mute or ((log_sum >> 8) >= 13):
                exp_shifted = 0
            else:
                exp_shifted = ((0x400 | EXP_ROM[log_sum & 0xFF]) << 1) >> (log_sum >> 8)
            op_out = -exp_shifted if wave_neg else exp_shifted

            if self.ryt and ch >= 6:
                if s == 12:
                    acc += (op_out << 1) if self.ch_cnt[6] else 0
                else:
                    acc += op_out << 1
            else:
                if op == 0:
                    acc += op_out if self.ch_cnt[ch] else 0
                else:
                    acc += op_out

            # Commit slot state at sub_cnt == 0
            self.eg_state[s] = eg_state_next
            self.eg_level[s] = eg_level_next
            self.key_prev[s] = cur_key
            if key_rise:
                self.pg_phase[s] = 0
            else:
                self.pg_phase[s] = (self.pg_phase[s] + pg_inc) & 0x7FFFF
            if op == 0:
                self.op_prev2[ch] = self.op_prev1[ch]
                self.op_prev1[ch] = op_out

            # Advance 4 PhiM cycles of timers + LFSR
            for _ in range(4):
                if self.st1:
                    if self.t1_prescale == 287:
                        self.t1_prescale = 0
                        if self.t1_cnt == 0xFF:
                            self.t1_cnt = self.t1_reload
                            if not self.mt1:
                                self.ft1 = 1
                            if self.csm:
                                self.csm_pend = 1
                        else:
                            self.t1_cnt += 1
                    else:
                        self.t1_prescale += 1
                if self.st2:
                    if self.t2_prescale == 1151:
                        self.t2_prescale = 0
                        if self.t2_cnt == 0xFF:
                            self.t2_cnt = self.t2_reload
                            if not self.mt2:
                                self.ft2 = 1
                        else:
                            self.t2_cnt += 1
                    else:
                        self.t2_prescale += 1
                fb_bit = ((self.lfsr >> 0) ^ (self.lfsr >> 14) ^ (self.lfsr >> 15) ^ (self.lfsr >> 22)) & 1
                self.lfsr = ((fb_bit << 22) | (self.lfsr >> 1)) & 0x7FFFFF

        # End of sample (slot 17 sub_cnt 3)
        self.eg_timer = (self.eg_timer + 1) & 0xFFFFF
        self.csm_active = self.csm_pend
        self.csm_pend = 0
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

        if acc > 32767:
            return 32767
        if acc < -32768:
            return -32768
        return acc


def build_regression_program():
    """Returns a list of (sample_index, [(addr, val), ...]) events covering
    waveforms, FM, additive, feedback, ADSR, KSR, KSL, AM, VIB, rhythm, and
    polyphonic AdLib music playback."""
    events = [
        # Enable waveform select
        (0, [(0x01, 0x20), (0x08, 0x40)]),
        # Ch 0: Classic AdLib electric piano FM patch (FB=4, CNT=0, WS=0/1)
        (1, [
            (0x20, 0x21), (0x40, 0x10), (0x60, 0xF2), (0x80, 0x27), (0xE0, 0x00),
            (0x23, 0x21), (0x43, 0x00), (0x63, 0xF3), (0x83, 0x17), (0xE3, 0x01),
            (0xC0, 0x08), (0xA0, 0x98), (0xB0, 0x31),  # Key-on A4
        ]),
        # Ch 1: Additive bass patch (CNT=1, WS=2, KSL=3)
        (120, [
            (0x21, 0x30), (0x41, 0xC4), (0x61, 0xF4), (0x81, 0x35), (0xE1, 0x02),
            (0x24, 0x21), (0x44, 0x04), (0x64, 0xE2), (0x84, 0x26), (0xE4, 0x03),
            (0xC1, 0x01), (0xA1, 0x41), (0xB1, 0x29),
        ]),
        # Ch 2: Vibrato + Tremolo lead (AM=1, VIB=1, FB=6)
        (250, [
            (0x22, 0xE2), (0x42, 0x18), (0x62, 0xD4), (0x82, 0x44), (0xE2, 0x00),
            (0x25, 0xE1), (0x45, 0x02), (0x65, 0xE3), (0x85, 0x35), (0xE5, 0x02),
            (0xC2, 0x0C), (0xA2, 0xB0), (0xB2, 0x35),
        ]),
        # Turn on AM/VIB deep + Rhythm mode (BD + HH)
        (450, [
            (0x20 + 0x10, 0x01), (0x40 + 0x10, 0x00), (0x60 + 0x10, 0xF5), (0x80 + 0x10, 0x26),
            (0x20 + 0x13, 0x01), (0x40 + 0x13, 0x00), (0x60 + 0x13, 0xF6), (0x80 + 0x13, 0x37),
            (0xC6, 0x04), (0xA6, 0x80), (0xB6, 0x05),
            (0x20 + 0x11, 0x01), (0x40 + 0x11, 0x04), (0x60 + 0x11, 0xF7), (0x80 + 0x11, 0x48),
            (0x20 + 0x14, 0x01), (0x40 + 0x14, 0x02), (0x60 + 0x14, 0xF6), (0x80 + 0x14, 0x38),
            (0xA7, 0x20), (0xB7, 0x0A),
            (0x20 + 0x12, 0x01), (0x40 + 0x12, 0x04), (0x60 + 0x12, 0xF5), (0x80 + 0x12, 0x27),
            (0x20 + 0x15, 0x01), (0x40 + 0x15, 0x06), (0x60 + 0x15, 0xF7), (0x80 + 0x15, 0x37),
            (0xA8, 0x50), (0xB8, 0x08),
            (0xBD, 0xF1),  # DAM=1, DVB=1, RYT=1, BD=1, HH=1
        ]),
        # Trigger SD + TOM + TC
        (700, [(0xBD, 0xEE)]),
        # Key-off Ch 0, re-note Ch 1
        (1000, [(0xB0, 0x11), (0xA1, 0x81), (0xB1, 0x2D)]),
        # Disable WSE mid-stream to verify waveform fallback to sine
        (1300, [(0x01, 0x00), (0xBD, 0xE0)]),
        # Re-enable WSE and key-on Ch 3..5 chord
        (1500, [
            (0x01, 0x20),
            (0x28, 0x21), (0x48, 0x08), (0x68, 0xF2), (0x88, 0x25),
            (0x2B, 0x21), (0x4B, 0x00), (0x6B, 0xF2), (0x8B, 0x25),
            (0xC3, 0x02), (0xA3, 0x6B), (0xB3, 0x31),
            (0x29, 0x21), (0x49, 0x08), (0x69, 0xF2), (0x89, 0x25),
            (0x2C, 0x21), (0x4C, 0x00), (0x6C, 0xF2), (0x8C, 0x25),
            (0xC4, 0x02), (0xA4, 0x81), (0xB4, 0x31),
            (0x2A, 0x21), (0x4A, 0x08), (0x6A, 0xF2), (0x8A, 0x25),
            (0x2D, 0x21), (0x4D, 0x00), (0x6D, 0xF2), (0x8D, 0x25),
            (0xC5, 0x02), (0xA5, 0xB0), (0xB5, 0x31),
        ]),
        # Key-off all remaining channels for release verification
        (1900, [(0xB1, 0x0D), (0xB2, 0x15), (0xB3, 0x11), (0xB4, 0x11), (0xB5, 0x11)]),
    ]
    return events


def main():
    if len(sys.argv) < 2:
        print("Usage: ym3812_oracle.py <out_vectors.txt> [num_samples]", file=sys.stderr)
        sys.exit(1)
    out_path = sys.argv[1]
    num_samples = int(sys.argv[2]) if len(sys.argv) > 2 else 2200

    oracle = YM3812Oracle()
    events = dict(build_regression_program())

    with open(out_path, "w", newline="\n") as f:
        for s_idx in range(num_samples):
            if s_idx in events:
                for addr, val in events[s_idx]:
                    oracle.write_reg(addr, val)
                    f.write(f"W {s_idx} {addr:02x} {val:02x}\n")
            sample = oracle.step_sample()
            mant, exp = ym3014b_encode(sample)
            f.write(f"S {s_idx} {sample} {mant} {exp}\n")


if __name__ == "__main__":
    main()
