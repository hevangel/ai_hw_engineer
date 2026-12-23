# Test plan: sega_sg_1000

| Script | Checks |
|---|---|
| `tb/tb_top.sv` | RAM and pad-port mirrors, joypad bits, open bus, cartridge write protection, PSG WAIT |
| `scripts/test_software.py` | diagnostic cartridge against MAME at 15 checkpoints and two tones; three games with scripted joypad |
| `scripts/test_backend.py` | real server on the RTL: controls, run, audio, capture, upload, request validation |
| `scripts/run_synth.sh` | synthesis, no latches |

Oracle: MAME runs the same cartridge and input script. It was written
independently of this RTL.
