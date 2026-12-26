# Test plan — PDP-1 Am29xx

## Levels

1. **Lint** — `scripts/run_lint.sh`: Verilator `--lint-only -Wall` over the
   system, the Am2901 pair and the Am2910. Waivers are local and explained:
   `UNOPTFLAT` (the Y→shift→D path is gated by the destination-code mux),
   `PINCONNECTEMPTY` (unused chip status pins), `UNUSEDPARAM` (the constants
   header is included per module).
2. **Instruction-level oracle** — every directed program runs on the RTL and on
   the SIMH PDP-1 simulator with the same memory image; the comparison covers
   PC, AC, IO and OV at each instruction start and stops at the first mismatch.
   This is the primary correctness gate.
3. **Directed programs** (`tests/`): `arith` (positive/negative zero, end-around
   carry, overflow, borrow), `logic`, `shift` (all twelve subcodes, single and
   multi-step), `jumps` (jmp/jsp/cal/jda/xct/indirect return), `skip` (every
   member plus the inverted form), `index` (idx/isp/sad/sas), `operate`
   (cla/cma/lat/cli/clf/stf), `smoke` (load/store/logic/shift) and `demo`
   (display + typewriter for the panel).
4. **Synthesis** — `scripts/run_synth.sh`: Yosys elaboration with a memory
   stub, `check` and cell/latch counts.
5. **Panel smoke** — load the demo, run to halt, verify display points and
   typewriter codes arrive, capture an FST.

6. **Instruction proof** — `scripts/run_formal.py`: bounded model checking of
   one arbitrary instruction from reset, by opcode group, with cover jobs
   (states that must be reachable) and mutant jobs (faults that must be
   caught). Needs `yosys` and `yosys-abc`; about four minutes.
7. **Differential fuzz** — `scripts/run_fuzz.sh COUNT SEED` against SIMH,
   `mus` and `dis` included (SIMH without `MDV` executes the same steps).
8. **Devices and Spacewar!** — the `scripts/test_*.py` runs in `run_all.sh`,
   compared with SIMH where it models the device. `test_spacewar.py` compares
   every plotted point, with the game idle and with scripted control boxes.
9. **Console and panel** — `test_console.py` presses every console key on the
   RTL, in both memory modules, and compares READ IN of the Spacewar! tape
   with SIMH's `boot ptr`; `test_panel.py` uploads the tape to the web server
   and runs it with the same keys.

## Not compared with SIMH

The clock (SIMH follows wall time), the light pen (needs SIMH's display
window) and illegal-instruction halts (SIMH continues past most of them).
These are checked against the specification.

## Regression command sequence

```sh
sh system/pdp1_am29xx/scripts/run_lint.sh
# RTL side
system/pdp1_am29xx/work/obj/Vpdp1_am29xx --batch --image work/arith.hex --trace work/arith.trace --max-micro 400
# Oracle side (pinned Ubuntu container)
bash system/pdp1_am29xx/scripts/oracle_simh.sh arith
python3 system/pdp1_am29xx/scripts/oracle_compare.py arith
sh system/pdp1_am29xx/scripts/run_synth.sh
```
