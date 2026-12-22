# Test plan: ATI EGA Wonder

Not executable yet; blocked on the specification gaps in [spec](../spec/spec.md) section 6. Planned checks, to be made concrete once registers are sourced:

- Register read/write and reset values for the EGA set and each ATI port.
- Whole-frame comparison against an independent model for every mode in the manual's Table F-1 and App. E list, on each monitor conversion path.
- Switch decoding: every row of manual Tables A-1 to A-3 and B-1 to B-4, including SafetySwitch with SW8 off.
- SoftSense mode auto-switching between colour modes and between monochrome modes.
- Authentic software: EGATEST, SMS/SuperSwitch and standard DOS EGA/CGA/Hercules programs on the 8086 harness.
