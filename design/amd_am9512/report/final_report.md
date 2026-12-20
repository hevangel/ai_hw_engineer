# Am9512 implementation and review follow-up

## Review disposition

The December 4 review covered rounding, the arithmetic oracle, CHSD, finite
exponent boundaries, busy data transfers, END and verification claims.
The follow-up is tracked in [issue #120](https://github.com/hevangel/ai_hw_engineer/issues/120).
The [escaped-defect note](../../../failure_notes/2026-12-04-amd-am9512-review.md)
records how these defects passed the original tests.

| Review finding | Resolution and evidence |
|---|---|
| 1. Add/subtract rounding | Preserve discarded alignment and carry bits. Borrow below the accumulator when subtracting a truncated smaller operand. Directed halfway, carry and cancellation cases pass in both precisions. |
| 2. Shared arithmetic oracle | Evaluate exact fractions in Python and round once using quotient and remainder. The random mix stresses nearby exponents and offsets around the precision. |
| 3. CHSD zero encoding | Preserve the sign and fraction of the zero operand. S reports the retained sign bit and Z is set. |
| 4. Exponent boundaries | Apply E = 1 through 254 or 2046 after rounding. Underflow returns zero. Overflow sets V and packs the low exponent bits. Directed cases check both sides of each limit for every arithmetic command. |
| 5. Busy stack-byte transfers | PAUSE holds data reads and writes until the result commits. Status remains readable during execution. Directed SDIV/DDIV tests check lower stack contents and exactly one acknowledged transfer. |
| 6. END pulse | Completion sets a register. With EACK tied low, END stays high across both half periods and drops on the next rising edge. |
| 7. Missing directed tests | Check PAUSE, reset during division, EACK, SVACK, status and ERR clearing, and both service-request variants of every command. |
| 8. Status clearing | The spec records that issue clears previous status flags. Simulation sees Busy with the previous sign and divide flags cleared. |
| 9. Assumption markers | Inline annotations cover sampled handshakes, busy interlock, reset stack value, CHSD zero sign, exponent results, ERR timing and the vacated slot. |

The [specification and assumption ledger](../spec/spec.md) cites the source
passages for those choices. The primary source is the Am9512 chapter,
printed pp. 4-27 to 4-39. [AMD Am9500 Peripheral Products Interface Guide (1980)](https://bitsavers.trailing-edge.com/components/amd/_dataBooks/1980_AMD_Am9500_Peripheral_Products_Interface_Guide.pdf)

## Verification results

Checks ran in `ai-hw-engineer:base-rebuild` with Verilator 5.052, Python
3.14.4, Yosys 0.69 and SBY 0.70.

### Command table and lint

`generate_commands.py --check` confirmed the generated opcodes are current.
`verilator --lint-only -Wall` passed on the top, parameterized FPU and divider.

### Simulation

The default run passed 12,192 vectors, including 192 directed command and
service-request vectors. It also passed nine literal AMD Table 3 result
examples and the directed pin sequences. Seeds 1 to 4 passed 20,192 vectors
per seed.
Across the five runs, 92,000 random cases and 960 directed vector executions
passed. The vectors compare all 16 stack bytes, status, END, ERR and SVREQ.

With the original RTL from `1898e17a`, the new bench failed on the data read
queued during SDIV. Running the vector replay alone against that RTL also
failed the just-above-halfway result in both precisions.

### Formal transport

BMC passed to depth 12 with Z3. ABC PDR proved the transport assertions and
all 14 covers reached, including busy status polling, queued stack reads,
stack writes and command writes, CHSD zero preservation and reset during a
command. The abstract FPU supplies arbitrary result bits and completion
latency. The simulation checks the arithmetic datapath.

### Synthesis

Yosys four-LUT synthesis passed `check -assert`, with 89,581 LUTs and
90,593 total cells across the hierarchy.

## Reproduction

Run the complete flow and the extended vector seeds from the worktree root.

```sh
docker run --rm -v "$PWD:/repo" -w /repo ai-hw-engineer:base-rebuild \
  sh design/amd_am9512/scripts/run_all.sh
docker run --rm -v "$PWD:/repo" -w /repo ai-hw-engineer:base-rebuild \
  sh -c 'for seed in 1 2 3 4; do
    sh design/amd_am9512/scripts/run_sim.sh --random 20000 --seed "$seed" || exit
  done'
```

The functional scope leaves original execution-cycle counts, electrical
timing and physical silicon behavior unverified. Historical host software
is a remaining qualification gap on issue #120. The Table 3 fixtures replay
manufacturer-published result words through the reconstructed bus.
