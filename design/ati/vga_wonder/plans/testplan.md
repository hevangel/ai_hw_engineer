# Test plan: ATI VGA Wonder

| Script | Checks |
| --- | --- |
| `scripts/check_modes.py` | ROM mode sets against manual Appendix B |
| `scripts/check_frames.py` | BIOS on the RTL card, pixel comparison of text, planar, packed, interlaced, CGA and Hercules frames against images rebuilt from what the CPU wrote |
| `scripts/check_timing.py` | clock outputs and CRTC values against VGA, VESA and 8514 rates |
| `scripts/check_dos.py` | VINSTALL, L43, CLR and VVESA from ATI's utility disk, with frame comparison |
| `scripts/check_mouse.py` | bus mouse counters, buttons, interrupt and addresses |
| `scripts/check_core_compat.sh` | the IBM VGA core's lockstep tests with `ATI_VGA_EXT` |

Not covered: ATI display drivers, Windows, comparison of ATI register behaviour with 86Box, B4h write-protect groups one by one, CGA text modes.
