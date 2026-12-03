# Test plan: XC2064

All entry points are in `scripts/`; `run_sim.sh` runs every scenario below and the oracle
checks. Reference files are fetched by `fetch_refs.sh` (spec section 2, R2).

| ID | Scenario | Stimulus | Independent check |
|---|---|---|---|
| T1 | XACT TEST1 load, slave serial | TEST1.RBT bits on DIN/CCLK; also a directed stop at exactly LC clocks (`startup_lc`) | memory equals the RBT frames bit for bit; DONE stays Low at LC clocks, logic/I-O/DONE at LC+1/LC+2/LC+3; decoded CLB/IOB settings vs TEST1.LCA (`check-lca`) |
| T2 | TEST1 in master serial, master low, master high, peripheral | serial PROM, byte PROM (LSB first, both address directions), write strobes | memory equality and start-up timing |
| T3 | Random-frame load | random interconnect bits, constrained CLB/IOB fields | memory equality |
| T4 | Daisy chain, lead in slave, master serial and peripheral mode | two-device stream, LC = 40 + 2 x 12,004 + 2 | both memories, lead start-up timing, equal clock counts |
| T5 | Abort | RESET Low mid-load, then full reload | memory and start-up after reload |
| T6 | Reprogram | DONE/PROG pulled Low for 1 and 2 clocks (ignored) then 4 clocks (accepted) after DONE, second stream | short glitches ignored, 4-clock pulse clears and holds outputs/storage, second memory loaded |
| T7 | Missing frame | stream with one frame removed, LC + 200 clocks | DONE stays Low, memory not full |
| T8 | Power-down and RESET after configuration | PWRDWN Low/High, RESET Low | outputs off, direct inputs High, storage reset, DONE Low two clocks after PWRDWN, no reconfiguration on RESET |
| T9 | CLB/IOB behavior, 4 seeds x 600 steps | random legal CLB/IOB configurations encoded into a bitstream and loaded through the pins; one input change per CLB per step; I/O clock or pad/O/TS changes | Python reference model of spec sections 4.2-4.3 and A1-A7 predicts X, Y, Q, I, pad drive |
| T10 | Full chip, TEST1 | TEST1.RBT through the pins of `xc2064` | memory; start-up; every routed TEST1.LCA net's sinks resolve to its driver (`check-nets`); all 442 sink labels vs union-find (`check-route`) |
| T11 | Full chip, nine XACT bitstreams (openxc2064) | XACT's own serial stream from each .BIT | memory; start-up; all 442 sink labels vs union-find |
| T12 | Full chip, pin-level designs, 3 seeds | `logic`, `counter` (GCLK, RESET), `shift` (ACLK, direct connections), `iob` (three-state, latched input, edge clock) placed and routed on the graph | every observed output pad vs a behavioral model of the intended design |
| T13 | Readback, TEST1 with each option (command, once, never), two requests | M0 Low-High, 11,700 CCLK each | RDATA sequence equals dummy bits + stored cells + stop/start bits, then not driven; "once" answers only the first request, "never" none (`check-readback`) |
| T14 | Crystal oscillator, half periods 130/200/331 ns | `osc` design: ACLK code 63 clocks a counter; the testbench delay line closes XTL1 -> XTL2; brief PWRDWN pulse | counter = XTL1 rising edges after start-up mod 8 (`check-osc`); XTL1 high-Z during PWRDWN and resumes after |
| T15 | Delay model fit | XACT TEST1 `Netdelay` (75 points) | fit RMS < 2 ns, leave-one-net-out RMS < 4 ns, parameters equal the committed `src/xc2064_delay_params.json` |
| T16 | Timing simulation, 3 seeds | `paths` design (six pad -> CLB -> pad paths), delays from the model | each output changes exactly the model's two interconnect delays after its input (10 ps sampling); levels correct |

Sensitivity: a variant of the interconnect with every bidirectional connection made one-way
fails T10-T12 (TEST1 387/442 sinks; logic 937/1,800, counter 235/477, shift 184/484 pin
samples).

T9 excludes configurations that can ring through Q (transparent latch, G-derived clock, or
set and reset both enabled while a table reads Q) and steps whose result depends on a
clock/data race; a CLB with such a step would be excluded from then on (none occurred).
