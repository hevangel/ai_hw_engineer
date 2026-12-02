# Test plan: XC2064

All entry points are in `scripts/`; `run_sim.sh` runs every scenario below and the oracle
checks. Reference files are fetched by `fetch_refs.sh` (spec section 2, R2).

| ID | Scenario | Stimulus | Independent check |
|---|---|---|---|
| T1 | XACT TEST1 load, slave serial | TEST1.RBT bits on DIN/CCLK | memory equals the RBT frames bit for bit; logic/I-O/DONE at LC-2/LC-1/LC; decoded CLB/IOB settings vs TEST1.LCA (`check-lca`) |
| T2 | TEST1 in master serial, master low, master high, peripheral | serial PROM, byte PROM (LSB first, both address directions), write strobes | memory equality and start-up timing |
| T3 | Random-frame load | random interconnect bits, constrained CLB/IOB fields | memory equality |
| T4 | Daisy chain, lead in slave, master serial and peripheral mode | two-device stream, LC = 40 + 2 x 12,004 + 2 | both memories, lead start-up timing, equal clock counts |
| T5 | Abort | RESET Low mid-load, then full reload | memory and start-up after reload |
| T6 | Reprogram | DONE/PROG pulled Low after DONE, second stream | outputs/storage held, second memory loaded |
| T7 | Missing frame | stream with one frame removed, LC + 200 clocks | DONE stays Low, memory not full |
| T8 | Power-down and RESET after configuration | PWRDWN Low/High, RESET Low | outputs off, direct inputs High, storage reset, DONE Low two clocks after PWRDWN, no reconfiguration on RESET |
| T9 | CLB/IOB behavior, 4 seeds x 600 steps | random legal CLB/IOB configurations encoded into a bitstream and loaded through the pins; one input change per CLB per step; I/O clock or pad/O/TS changes | Python reference model of spec sections 4.2-4.3 and A1-A7 predicts X, Y, Q, I, pad drive |

T9 excludes configurations that can ring through Q (transparent latch, G-derived clock, or
set and reset both enabled while a table reads Q) and steps whose result depends on a
clock/data race; a CLB with such a step would be excluded from then on (none occurred).
