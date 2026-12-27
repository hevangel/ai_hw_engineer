# Test plan: ti_tms9918a

| Item | Where |
|---|---|
| Auto-increment, read-ahead, address wrap, latch reset | `tb/vdp_harness.cpp` |
| F flag, interrupt enable/clear, 262×342 frame | `tb/vdp_harness.cpp` |
| Fifth sprite, coincidence | `tb/vdp_harness.cpp` |
| All modes, sprite sizes, magnification, early clock: screen/VRAM exact | `system/sega_sg_1000/scripts/test_software.py` (MAME oracle) |
| Real software | three homebrew games, same script |
