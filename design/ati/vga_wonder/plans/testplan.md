# Test plan: ATI VGA Wonder

Current: `scripts/check_modes.py` (ROM mode sets against manual Appendix B).

Planned with RTL: register read/write and reset; EEPROM protocol; frame comparison for each mode against an image rebuilt from the ROM font and the manual's memory formats; comparison of ATI register behaviour with 86Box; DOS software.
