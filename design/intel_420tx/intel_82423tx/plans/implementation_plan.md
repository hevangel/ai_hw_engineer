# Implementation plan

1. Done: buffers, the three data paths and parity as a chip of its own, with a
   random testbench, formal checks and synthesis.
2. Remove the data path from the [82424TX](../../intel_82424tx/) model, which
   still holds posted and buffered data itself, and have it drive this chip's
   control pins. Its `cdc_post`, `cdc_mpost`, `cdc_target`, `cdc_pci`,
   `cdc_dram` and `cdc_l2` blocks all carry data, so each changes.
   One gap to settle first: the processor also reads the controller's own
   registers, and the assumed protocol gives this chip no way to carry that
   byte to HD.
3. Put the pair on the [saturn_486](../../../../system/saturn_486/) board and
   rerun its self test, set-up firmware and FreeDOS boots.
