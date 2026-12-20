# 2026-11-29 — 80386: a stale replay binary hid a real-mode regression

**Design:** `design/intel_80386/intel_80386dx` (`intel_80386_core`).
**Found by:** rerunning the SingleStepTests real-mode gate after noticing that `work/verilator/replay` was older than the RTL.

## What broke

1. **The gate script failed silently.** Moving the protected-mode states into `src/intel_80386_core_pm.svh` added an `` `include ``. `scripts/build_replay.sh` passed no `-I` path, so Verilator failed. The bench run that followed used the previous M1 binary. That run printed `GATE PASS` twice during this work, and commit `6433800` went out with that claim implied.
2. **The regression it hid.** The rewritten core reset the CS cache to a code-type attribute (9Bh, execute/read). In real mode, writes through a `CS:` override then failed the segment write check and raised #GP. The real 386 and the Bochs oracle both treat the real-mode CS cache as a writable data segment (93h). Against the real binary, 15,631 capture records failed. Every one was a `CS:`-override write (for example `add [cs:bp+di+4Eh],cl`).

## Why verification missed it

- I suppressed the build's output with `> /dev/null` when chaining it with the run, so the failed build and the stale-binary run looked like a pass.
- The Bochs lockstep runs did not catch the reset value. The bench loads the trace's CS cache after reset, so the RTL's reset attributes never took effect there.

## Fix and re-verification

- **Include path.** `build_replay.sh` passes `-I src`. `build_trace.sh` already did.
- **Reset value.** CS resets with attribute 10093h.
- **Gate:** a fresh build gives 1,758,671 pass and 20 fail, exactly the listed open records.
- **Lockstep:** the runs were repeated with the fixed core (see the report).

## Prevention

- A gate run reports the timestamp of the binary it used, and the result is not trusted unless that binary is newer than every RTL source. A future `run_vectors.sh` change should enforce this.
- Never discard a build's output in a chained gate command. Keep the log and check the exit status.
- Reset values are checked directly. The reset-state comparison in `tb_trace` (RTL reset state against the trace's first state) is printed in every lockstep log; differences are listed in the report.
