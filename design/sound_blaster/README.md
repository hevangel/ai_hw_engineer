# Creative Sound Blaster Family (1.0+C/MS, 2.0, Pro 2, 16)

The **Creative Sound Blaster** family (1989–1992) defined IBM PC multimedia audio by pairing Yamaha OPL FM synthesis with Creative's DSP for DMA/direct PCM playback, stereo mixers (CT1345 / CT1745), and (on SB 1.0) dual Philips SAA1099 C/MS sockets.

## First introduced

**1989** (Sound Blaster 1.0), **1991** (Sound Blaster 2.0), **1992** (Sound Blaster Pro 2 CT1600 and Sound Blaster 16). Exact first-shipment days are not claimed here.

## Profiles (`parameter CARD_MODE`)

- `CARD_MODE = 0`: **Sound Blaster 1.0 + C/MS** — `yamaha_ym3812` OPL2 + `sb_dsp` v1.05 + dual `philips_saa1099` (`220h`–`223h`)
- `CARD_MODE = 1`: **Sound Blaster 2.0** — `yamaha_ym3812` OPL2 + `sb_dsp` v2.01 (auto-init 8-bit DMA)
- `CARD_MODE = 2`: **Sound Blaster Pro 2** — `yamaha_ymf262` OPL3 + `sb_mixer` (CT1345) + `sb_dsp` v3.02
- `CARD_MODE = 3`: **Sound Blaster 16** — `yamaha_ymf262` OPL3 + `sb_mixer` (CT1745) + `sb_dsp` v4.05 (8/16-bit DMA, IRQ/DMA config & status registers)

## Verification

```sh
sh design/sound_blaster/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Verification report](report/final_report.md)
