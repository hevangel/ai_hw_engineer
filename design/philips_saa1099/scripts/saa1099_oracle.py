#!/usr/bin/env python3
"""Clean-room independent reference model of the Philips SAA1099 stereo PSG."""

import sys


def eval_env(ctrl: int, ph: int, env_dir: int, ended: int, is_right: bool) -> int:
    shape = (ctrl >> 1) & 7
    res3 = (ctrl >> 4) & 1
    if shape == 0:
        raw = 0
    elif shape == 1:
        raw = 15
    elif shape == 2:
        raw = 0 if ended else (15 - ph)
    elif shape == 3:
        raw = 15 - ph
    elif shape == 4:
        raw = 0 if ended else ((15 - ph) if env_dir else ph)
    elif shape == 5:
        raw = (15 - ph) if env_dir else ph
    elif shape == 6:
        raw = 0 if ended else ph
    else:
        raw = ph
    if res3:
        raw &= 0xE
    if is_right and (ctrl & 1):
        return 15 - raw
    return raw


class SAA1099Oracle:
    def __init__(self):
        self.amp_l = [0] * 6
        self.amp_r = [0] * 6
        self.freq = [0] * 6
        self.octave = [0] * 6
        self.freq_en = 0
        self.noise_en = 0
        self.noise_ctrl = [0, 0]
        self.env_ctrl = [0, 0]
        self.sound_en = 0
        self.freq_reset = 0
        self.tone_cnt = [0] * 6
        self.tone_out = [0] * 6
        self.noise_cnt = [0, 0]
        self.noise_lfsr = [1, 1]
        self.env_phase = [0, 0]
        self.env_dir = [0, 0]
        self.env_ended = [0, 0]

    def write_reg(self, addr: int, val: int):
        addr &= 0x1F
        val &= 0xFF
        if 0x00 <= addr <= 0x05:
            self.amp_l[addr] = val & 0xF
            self.amp_r[addr] = (val >> 4) & 0xF
        elif 0x08 <= addr <= 0x0D:
            self.freq[addr - 0x08] = val
        elif addr == 0x10:
            self.octave[0] = val & 7
            self.octave[1] = (val >> 4) & 7
        elif addr == 0x11:
            self.octave[2] = val & 7
            self.octave[3] = (val >> 4) & 7
        elif addr == 0x12:
            self.octave[4] = val & 7
            self.octave[5] = (val >> 4) & 7
        elif addr == 0x14:
            self.freq_en = val & 0x3F
        elif addr == 0x15:
            self.noise_en = val & 0x3F
        elif addr == 0x16:
            self.noise_ctrl[0] = val & 3
            self.noise_ctrl[1] = (val >> 4) & 3
        elif addr == 0x18:
            self.env_ctrl[0] = val
            self.env_phase[0] = 0
            self.env_dir[0] = 0
            self.env_ended[0] = 0
        elif addr == 0x19:
            self.env_ctrl[1] = val
            self.env_phase[1] = 0
            self.env_dir[1] = 0
            self.env_ended[1] = 0
        elif addr == 0x1C:
            self.sound_en = val & 1
            self.freq_reset = (val >> 1) & 1

    def mix_now(self):
        acc_l = 0
        acc_r = 0
        if self.sound_en:
            for c in range(6):
                t_bit = self.tone_out[c]
                n_bit = (self.noise_lfsr[0] & 1) if c < 3 else (self.noise_lfsr[1] & 1)
                if c == 2 and (self.env_ctrl[0] & 0x80):
                    ch_l = eval_env(self.env_ctrl[0], self.env_phase[0], self.env_dir[0], self.env_ended[0], False)
                    ch_r = eval_env(self.env_ctrl[0], self.env_phase[0], self.env_dir[0], self.env_ended[0], True)
                elif c == 5 and (self.env_ctrl[1] & 0x80):
                    ch_l = eval_env(self.env_ctrl[1], self.env_phase[1], self.env_dir[1], self.env_ended[1], False)
                    ch_r = eval_env(self.env_ctrl[1], self.env_phase[1], self.env_dir[1], self.env_ended[1], True)
                else:
                    ch_l = self.amp_l[c]
                    ch_r = self.amp_r[c]

                fe = (self.freq_en >> c) & 1
                ne = (self.noise_en >> c) & 1
                if fe and ne:
                    out_hi = 1 if (t_bit and n_bit) else 0
                elif fe:
                    out_hi = t_bit
                elif ne:
                    out_hi = n_bit
                else:
                    out_hi = 0

                if fe or ne:
                    acc_l += (ch_l << 8) if out_hi else -(ch_l << 8)
                    acc_r += (ch_r << 8) if out_hi else -(ch_r << 8)
        return acc_l, acc_r

    def step_sample(self):
        out_l, out_r = 0, 0
        for tick_idx in range(144):
            if tick_idx == 143:
                out_l, out_r = self.mix_now()
            if self.freq_reset:
                self.tone_cnt = [0] * 6
                self.tone_out = [0] * 6
                self.noise_cnt = [0, 0]
                self.noise_lfsr = [1, 1]
            else:
                tone_wrap = [1 if self.tone_cnt[c] == 0 else 0 for c in range(6)]
                env_trig = [
                    1 if ((self.env_ctrl[0] & 0x80) and not (self.env_ctrl[0] & 0x20) and tone_wrap[1]) else 0,
                    1 if ((self.env_ctrl[1] & 0x80) and not (self.env_ctrl[1] & 0x20) and tone_wrap[4]) else 0,
                ]
                for c in range(6):
                    if self.tone_cnt[c] == 0:
                        self.tone_cnt[c] = (511 - self.freq[c]) << (8 - self.octave[c])
                        self.tone_out[c] ^= 1
                    else:
                        self.tone_cnt[c] -= 1
                for i in range(2):
                    if self.noise_ctrl[i] == 3:
                        n_tick = tone_wrap[0] if i == 0 else tone_wrap[3]
                    else:
                        if self.noise_cnt[i] == 0:
                            self.noise_cnt[i] = [255, 511, 1023][self.noise_ctrl[i]]
                            n_tick = 1
                        else:
                            self.noise_cnt[i] -= 1
                            n_tick = 0
                    if n_tick:
                        fb = ((self.noise_lfsr[i] >> 0) ^ (self.noise_lfsr[i] >> 7)) & 1
                        self.noise_lfsr[i] = ((fb << 17) | (self.noise_lfsr[i] >> 1)) & 0x3FFFF
                for i in range(2):
                    if env_trig[i] and not self.env_ended[i]:
                        step_sz = 2 if (self.env_ctrl[i] & 0x10) else 1
                        if self.env_phase[i] >= (16 - step_sz):
                            self.env_phase[i] = 0
                            shape = (self.env_ctrl[i] >> 1) & 7
                            if shape in (2, 6):
                                self.env_ended[i] = 1
                            elif shape == 4:
                                if self.env_dir[i]:
                                    self.env_ended[i] = 1
                                else:
                                    self.env_dir[i] = 1
                            elif shape == 5:
                                self.env_dir[i] ^= 1
                        else:
                            self.env_phase[i] += step_sz
        return out_l, out_r


def main():
    out_path = sys.argv[1]
    num_samples = int(sys.argv[2]) if len(sys.argv) > 2 else 1200
    oracle = SAA1099Oracle()
    events = {
        0: [
            (0x1C, 0x02), (0x1C, 0x01),  # freq reset pulse, then sound enable
            (0x00, 0xF8), (0x01, 0x8F), (0x02, 0xCC), (0x03, 0xAA), (0x04, 0x7E), (0x05, 0xE7),
            (0x08, 0x80), (0x09, 0xC0), (0x0A, 0x40), (0x0B, 0x90), (0x0C, 0xF0), (0x0D, 0x60),
            (0x10, 0x54), (0x11, 0x65), (0x12, 0x76),
            (0x14, 0x3F), (0x15, 0x00),
        ],
        300: [
            # Enable noise on ch 3 & ch 5, envelope 0 (repetitive triangle, invert R) on ch 2
            (0x16, 0x31), (0x15, 0x28), (0x18, 0x8B), (0x19, 0x97),
        ],
        700: [
            # Combined tone+noise on ch 0..2, mute ch 4
            (0x14, 0x2F), (0x15, 0x07), (0x08, 0xE0), (0x10, 0x66),
        ],
        1050: [
            # Disable sound globally -> must go silent
            (0x1C, 0x00),
        ],
    }
    with open(out_path, "w", newline="\n") as f:
        for s in range(num_samples):
            if s in events:
                for addr, val in events[s]:
                    oracle.write_reg(addr, val)
                    f.write(f"W {s} {addr:02x} {val:02x}\n")
            l, r = oracle.step_sample()
            f.write(f"S {s} {l} {r}\n")


if __name__ == "__main__":
    main()
