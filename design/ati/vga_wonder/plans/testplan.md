# Test plan: ATI VGA Wonder

Current: `scripts/check_modes.py` (ROM mode sets against manual Appendix B).

`scripts/check_frames.py`: BIOS on the RTL card, pixel comparison of 720x400 text, 640x480x16 and 132x44 text.

Still planned: register read/write and reset; EEPROM protocol; frame comparison for each mode against an image rebuilt from the ROM font and the manual's memory formats; comparison of ATI register behaviour with 86Box; DOS software.
