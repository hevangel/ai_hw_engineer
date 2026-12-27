# Yamaha YM3812 (OPL2) Test Plan

## 1. Directed Hardware & Bus Tests
- **Reset state:** After `rst_n=0` or `ic_n_i=0`, status reads `8'h00`, `irq_n_o=1`, `sample_o=0`, `d_oe_o=0`.
- **AdLib detection sequence:** Write `0x04=0x60` (mask both timers), `0x04=0x80` (IRQ reset), verify status `0x00`; write `0x02=0xFF`, `0x04=0x21` (start T1, mask T2), advance >= 288 ΦM cycles, verify status `0xC0` and `irq_n_o=0`; reset IRQ (`0x04=0x80`), verify status `0x00` and `irq_n_o=1`.
- **Timer 2 & masking:** Verify Timer 2 period (1152 ΦM per count), `MT1`/`MT2` independent masking, and that `IRQ_RST=1` ignores bits `[6:0]`.
- **Bus OE safety:** `d_oe_o` is high if and only if `!cs_n_i && !rd_n_i`.

## 2. Synthesis & Operator Lockstep Tests (vs. Independent Oracle)
- **Waveforms (`WS 0..3`):** Verify `WSE=0` forces full sine regardless of `0xE0..0xF5`; `WSE=1` produces exact half-sine, abs-sine, and quarter-sine samples.
- **FM & Additive (`CNT=0/1`) + Feedback (`FB=0..7`):** Verify modulator-to-carrier phase modulation and self-feedback match the oracle sample-for-sample.
- **Envelope Generator (ADSR / KSR / KSL / TL / EGT):** Verify attack curve, decay to sustain level (`SL=15 -> 31`), sustaining (`EGT=1`) vs percussive (`EGT=0`) release, and key-off release to silence (`511`).
- **LFOs (AM & VIB) and CSM:** Verify AM depth (`DAM 0/1`), VIB depth (`DVB 0/1`), and CSM Timer-1 trigger.
- **Rhythm mode (`0xBD[5]=1`):** Verify BD, SD, TOM, TC, HH percussion synthesis and 23-bit LFSR noise behavior.
- **YM3014B DAC encoding:** Verify `dac_mant_o` and `dac_exp_o` match the floating-point encoding of `sample_o` on every valid sample.
- **Polyphonic music stream:** Replay a multi-channel, multi-patch AdLib music stream (chords + bass + melody + percussion) across >2,000 samples with 0 mismatches against the independent Python oracle.
