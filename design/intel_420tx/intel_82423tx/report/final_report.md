# 82423TX verification report

2026-12-28. `scripts/run_all.sh` passes with Verilator 5.020 and Yosys.

| Step | Result |
|---|---|
| Lint | No warnings |
| Formal: buffer | Proved: an accepted word comes out unchanged and in order, the count stays within four; covers reached |
| Formal: chip | Proved: when each bus is driven, read data reaching HD, DPUPE#, PCIDP; covers reached |
| Simulation | 2,000,000 random clocks, every output as a queue model of the specification; every path pushed, popped and overflowed |
| Synthesis | 2,856 generic cells, no latches |

Three faults put into the RTL (a given-up PCI write not dropped, the PCI read
buffer never emptied, FPE ignored) each make the simulation fail.

## Limits

- The control protocol is this project's assumption. The model in the testbench
  and the formal properties were written from the same specification, so they
  show the RTL follows it, not that Intel's chip did.
- Not connected to the 82424TX yet: that model still carries the data itself.
  No firmware or other software has run through this chip.
