# Test plan: ti_sn76489an

`tb/sn_harness.cpp`: tone half-periods against emu76489, periods 0 and 1,
all attenuation levels, eight noise modes against the documented shift
register, noise restart and READY duration. The SG-1000 system regression
additionally compares two playing tones with MAME.
