# Am2901: Q sampled the next word's F on RAMQD/RAMQU shifts — 2026-12-22

## What broke and how it was found

`design/amd_am29xx/amd_am2901/src/amd_am2901.sv` is the slice model that the
Am29xx PDP family shares. `system/pdp11_am29xx` found the bug while adding
the KE11-E EIS. In the first run of its directed test, MUL's low product
word was off by one bit position compared with SIMH. The cause was in the
slice model. On a RAMQD shift, Q15's input is F0 (through the chain's
RAM0 and Q3 pins). The model clocked Q at the rising edge in the same
evaluation in which the A/B read latches reopened on the RAM word just
written. F, and with it F0, could therefore change before Q sampled it, so Q
took the next word's bit. On the chip, Q's setup time ends before that
edge. The PDP-11 worked around it in its glue with a falling-edge flip-flop
(`qd_in`) between `r0_out[0]` and `q3_in[3]`. `system/pdp10_am29xx` had
already put falling-edge copies in front of its Q fills for the same reason.

## Root cause and why verification missed it

Q was a plain `always_ff @(posedge cp_i)`, while the read latches are
transparent HIGH and the RAM write is transparent LOW. In a zero-delay
simulation, reopening the read latches and clocking Q happen in the same
evaluation. Whether Q saw the old or the new F depended on scheduling.

The Am2901's own suite had seen the race and hidden it. The 1975 multiply
microcode wires Q15 to F0, and it failed the first time it ran in October.
The four-slice test fixture then got an `edge_hold_i`/`q3_hold_i` adapter
that held the pre-edge F0 across the edge. That was recorded as a board
timing obligation, and the model was left unchanged. The single-slice
oracle test drives the Q shift pins from C++, so they never depend on F.
After that, no test in the design wired a Q shift pin to an F output, so
every system that did had to find the race again.

## Fix and re-verification

- Model: Q's next value (F, or Q shifted with the Q3/Q0 pin) is computed
  combinationally and held by a master latch that is transparent while CP
  is LOW. The rising edge loads it into Q. The master latch is closed by the
  time the read latches reopen, so Q takes the current word's settled
  value. Nothing else in the model changed.
- New regression `scripts/run_race.sh` (`tb/race_top.sv`,
  `tb/race_driver.cpp`), now part of the design's `run_all.sh`. One slice
  has Q3 wired to its own F0 and Q0 to its own F3. The test runs two
  consecutive RAMQD and RAMQU words on the same register for every register
  value, Q value and fill (6,144 checks). On the unfixed model it fails at
  once (register 1, Q 0, RAMQD: Q 0 instead of 8). The fixed model passes.
- The fixture's `edge_hold` adapter is removed. Without it, the unfixed
  model fails the 1975 multiply on its first product. The fixed model
  passes all 69,732 products, the 98,304 oracle cases, the six formal tasks
  and synthesis.
- The PDP-11's `qd_in` flip-flop (and the datapath reset port it alone
  used) is removed. Q15 now takes `r0_out[0]` directly. As a negative
  check, the unfixed model without `qd_in` fails `tests/eis.s` against SIMH
  at instruction 39 (PSW 011, SIMH 001).

Every system that uses the model was rerun with its `scripts/run_all.sh`
in `hevangel/ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.71). SIMH
was built from simh/simh commit `45ccc784`, and `SIMH_PDP7`, `SIMH_PDP8`
with `SIMH_DIAGS`, `SIMH_PDP10` (pdp10-ka) and `SIMH_PDP11` were set.

| System | RAM+Q shift from F? | Result | Change |
|---|---|---|---|
| `pdp1_am29xx` | No (Q pins tied 0) | `run_all.sh` passes | None: all 15 traces and states are byte-identical to the unfixed model's |
| `pdp7_am29xx` | No (Q pins tied 0) | passes: directed vs SIMH, MAINDEC 701, CONTEST II, 40×2000 fuzz | None |
| `pdp8_am29xx` | No (Q pins tied 0) | passes: ISA vs ISS, MAINDEC-8E d0ab–d0gc vs SIMH, peripherals, TC08 | None |
| `pdp10_am29xx` | Yes, through its own falling-edge copies | passes: 6 directed vs SIMH, 21 KA10 diagnostics, 200×400 fuzz | None in the race fix. A follow-up moved the Q fills to the live outputs and removed `y0_q`; `rlsb_q` and `rmsb_q` stay for branch conditions |
| `pdp11_am29xx` | Yes (RAMQD: Q15 from F0) | see below | Glue workaround removed; same SIMH-matching results |

PDP-11: `run_all.sh` passes end to end (1,716 s). This covers the directed
tests against SIMH, including `eis.s` (223 MUL/DIV/ASH/ASHC cases); the
KE11-A unit test; MAINDEC-CQKC on the 11/20, 11/40, 11/40+KJ11 and
11/40+EIS builds; the paper-tape load and copy; fuzz (200×300 for each of
11/20, m40, EIS and FIS); TC11; the four UNIX stages; and synthesis. An
earlier full run failed one stage, the UNIX DC11 terminal. In that run the
SIMH side had dropped the typed `ls` (`#  /bin`, then `No command`), while
the RTL transcript was correct. Rerunning `run_unix.sh` passed, and so did
the final full run. That stage depends on host timing (a TCP line into
SIMH), as the boot lockstep's documented retry on SIMH clock ticks does;
it has nothing to do with the race.

On the PDP-11, `src/pdp11_tc11.sv` did not elaborate under Verilator
5.054 before this change: a function (`setpos`) called a task (`timer`),
which IEEE 1800-2023 13.4 forbids and 5.054 now rejects. `timer` has no
timing controls, so it is now a `function void` with the same behaviour.
This is a tool-version fix and has nothing to do with the race.

## Prevention

- A model whose timing contract leaves setup/hold to the board must not
  depend on the simulator's ordering for a legal board connection. If a
  test fixture has to add a hold adapter to make a legal wiring work, treat
  that as a model defect and fix it in the model. A fixture-only adapter
  hides the problem from every user of the model.
- The Am2901 regression now includes a test with the shift pins wired to
  F outputs. Designs with transparent latches feeding an edge-triggered
  register should have the same kind of test: wire an output that changes
  at the edge back to the register's input.
