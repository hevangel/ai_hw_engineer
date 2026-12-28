# PDP-7 Am29xx — implementation plan

Issue [hevangel/ai_engineer#468](https://github.com/hevangel/ai_engineer/issues/468).
Written after the fact to record the order the system was built in; the
results are in [the report](../report/final_report.md).

| Step | Content | State |
| --- | --- | --- |
| 1 | Datapath: 5× Am2901 (18-bit word in a 20-bit chain), AC and MQ as slice registers; link, PC, MA, EAE step counter as glue | done |
| 2 | Sequencer: Am2910 with a pipeline register and an opcode map; `scripts/ucasm.py` | done |
| 3 | Memory-reference instructions, one-level indirect, autoindex 10-17, OPR, LAW, XCT | done |
| 4 | Type 177 EAE: multiply, divide, normalize, long shifts, setup group | done |
| 5 | Extend mode and 32K words (Type 148), program interrupt, IORS, CAF | done |
| 6 | Devices: teleprinter and keyboard, paper-tape reader and punch, real-time clock | done |
| 7 | Harness, oracle against SIMH PDP-7, assembler, random generator | done |
| 8 | Web front panel, FST waveform, synthesis, documentation | done |
| 9 | Type 24 serial drum on the host memory port (`src/pdp7_drm.sv`) | done |
| 10 | Type 647 line printer control, line buffer on the host side (`src/pdp7_lpt.sv`) | done |
| 11 | Type 550 DECtape, unit 1, on the PDP-1 system's tape engine (`src/pdp7_dt.sv`) | done |
| 12 | Type 550 drives 0-7, off-reel, write lock, CAF on every drive | done |
| 13 | Type 340 display with the Type 342 symbol generator (`src/pdp7_dpy.sv`), against SIMH with a logging display | done |
| 14 | Paper-tape loading on the web panel; references to DEC's manuals | done |
