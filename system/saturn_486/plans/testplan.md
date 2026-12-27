# saturn_486 test plan

`scripts/run_sim.sh` builds the board and boots the pinned BIOS. It passes when
the BIOS banner is on screen, "No bootable device" has reached the debug port
and the DRAM model has no error. The firmware is the independent oracle: none
of it was written for this repository.

`scripts/run_setup.sh` assembles `fw/setup.s` and runs it with rows of 8 and
2 MB, then with 2, 0, 32, 8 and 2 MB. It is not an independent oracle: the
firmware and the chips were written from the same specifications. The
testbench's own counters guard against features being silently off.

There is no formal or synthesis step of its own; the chips carry theirs.
