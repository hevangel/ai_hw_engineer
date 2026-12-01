# AMD Am29540 — Final Verification Report

All gates were run with:

```sh
docker run --rm -e CCACHE_DISABLE=1 -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work \
  ai-hw-engineer:latest sh design/amd_am29xxx/members/am29540/scripts/run_all.sh
```

Result: exit code 0, `=== am29540: all gates passed ===`.

| Gate | Result |
| --- | --- |
| FFT-equivalence guard (`generate_oracle.py --check-table`) | `check_table PASS: R2/R4 (in-place & non-in-place), Bergland RVI (fwd/inv), and CONST1.S Hann shading verified.` |
| `verilator --lint-only -Wall` (5.054) | PASS |
| SBY `prove` (`smtbmc z3`, depth 8) | `DONE (PASS, rc=0)`, basecase and induction both pass |
| SBY `cover` (`smtbmc z3`, depth 24) | `DONE (PASS, rc=0)`, all 5 cover statements reached |
| SBY `bmc` (`smtbmc z3`, depth 24) | `DONE (PASS, rc=0)` |
| Verilator lockstep + closed-loop FFT | `cases=21378 checks=106895 failures=0`, `TEST PASSED` |
| Yosys 0.71 `synth; check -assert` | `4492` cells, `Found and reported 0 problems`; `7 $_DLATCH_P_` (TL + mode latches), `35` synchronous-reset FFs + `1 $_DFFE_PP_` |

## What the checks cover

- **Oracle self-check:** the Python oracle (`Am29540Oracle`) generates addresses from the pin-level model. Those addresses then drive complete transforms, which are checked against a direct DFT (error < 1e-12):
  - R2 at N = 4..32, in all four in-place `(DIT, PSD)` modes plus non-in-place DIF and DIT;
  - R4 at N = 4, 16 and 64, in the same modes;
  - Bergland RVI forward transform (output compared in Table 3-1 order) and inverse round-trip at N = 4..64;
  - `CONST1.S` second-half Hann shading through a modelled Am29528 `-cos` table.
- **Lockstep simulation:** every vector compares the RTL `a_o`, `a_oe_o`, `it_comp_o`, `fft_comp_o` and `even_odd_o` exactly against the oracle. The vectors cover:
  - latch transparency (only `SEL#·STRB#` / `TSEL#·TSTRB#` both LOW opens a latch);
  - `RESET/LOAD` offset `0xABC0` / `0xA500` / `0xF000` / `0xD000`, including isolation of the offset from coefficient addresses;
  - all 16 `AS` codes and `TL` = 0..4, 11 and 15;
  - 4,000 randomized cycles.
- **Closed-loop RTL FFT:** the C++ driver runs non-in-place R2 DIF/DIT at N = 16, non-in-place R4 DIF/DIT at N = 64, and an RVI forward-then-inverse round-trip at N = 32. Each transform is driven only by the RTL's address and flag outputs and checked against the DFT or the original input.

## Escaped issues found during bring-up

- **R2 coefficient scaling (caught by the oracle self-check before sign-off):** `CONST1` was first placed at `k << (15 - m)`, giving half the required angle. It is now `k << (16 - m)`, so the address represents `2πk/N` within the `2π/65536` angle space described in the handbook ("the angle π/2 … would have the address 4000₁₆"). RTL and oracle were corrected together; the handbook text is the external reference.

## Known limitations

- The behaviours listed in the ledger in [spec/spec.md](../spec/spec.md) are not printed in the datasheet as equations:
  - the `CONST1.S` bit-level form;
  - how RVI mode is detected and how its rows are skipped;
  - the `AS` mirroring used for two-operand steps;
  - Radix-4 with an even `TL`.

  These forms were chosen and checked by mathematical FFT equivalence. They have not been compared against a physical part or a captured trace.
- **No historical software:** no historical Am29540 microcode image is available, so the AMD handbook microcode (`ADR1/ADR2/CONST1` loop, `PASS 1 LOOP CAN DO SHADING`) is reflected only in the test structure, not executed.
- **Datasheet timing:** delays, setup/hold times and the 3-state electrical behaviour are not modelled. `a_oe_o` is the pad enable.
- **Formal clock assumption:** formal uses `clk2fflogic` and assumes `cp_i` toggles on every global step (ledger item 6).
