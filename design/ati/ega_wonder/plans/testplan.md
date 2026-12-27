# Test plan: ATI EGA Wonder

All checks run through `scripts/run_checks.sh`, against the Python stub (default) or the RTL (`EGAW_CARD=rtl`, done by `scripts/run_all.sh`). Expected values come from the manual, IBM CGA/MDA/Hercules and ISA behaviour, and the ROM's own tables, never from the RTL.

| Script | Checks | What it covers |
| --- | --- | --- |
| `check_softsense.py` | 10 | ATI GSDEMO1.COM through the BIOS NMI handler; SMS ENAB/DISAB before GSDEMO1 |
| `check_directed.py` | 17 | IBM CGA mode-register values, 6845 byte and word OUTs, Hercules configuration and graphics |
| `check_modes.py` | 37 | extended modes for five monitor types vs manual App. E, Table 1 and App. F |
| `check_frames.py` | 10 | full RTL card: frames for mode 3 text, mode 10h planar, a CGA program under SoftSense, SW8 OFF, word-OUT start address |

Not yet covered: frames in 132-column and MultiSync modes (needs the clock generator), switch Tables A-1 and B-1 to B-4, SafetySwitch with SW8 off, ETEST, FIFO overflow from software, 132-column modes on the Compaq setting.
