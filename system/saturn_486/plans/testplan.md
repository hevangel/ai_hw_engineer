# saturn_486 test plan

`scripts/run_sim.sh` builds the board and boots the pinned BIOS. It passes when
the BIOS banner is on screen, "No bootable device" has reached the debug port
and the DRAM model has no error. The firmware is the independent oracle: none
of it was written for this repository.

There is no formal or synthesis step of its own; the chips carry theirs.
