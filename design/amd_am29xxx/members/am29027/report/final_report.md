# Am29027 final report

Implementation of the AMD Am29027 floating-point accelerator against the
1990 datasheet (Publication # 09114 Rev. C Amendment /0). Scope, protocol
and operand semantics are in `../spec/spec.md`; the verification plan and
its outcomes are in `../plans/testplan.md`.

## Deliverables

- `src/amd_am29027_alu.sv` — the combinational ALU core: all 13 FP base
  operations, 8 integer base operations, MOVE P, the input sign-change
  blocks (Table 10), the output sign block (Table 6), the on-chip
  constant stores (Tables 7-8), exact-rational internal datapath
  (3200-bit alignment window covering the full DP exponent span), IEEE/
  DEC/IBM encode with SAT/TRP/BU/SU/BS/AP rounding controls, and the
  Table 11 flag/status organization.
- `src/amd_am29027.sv` — the bus-side pipeline: transaction decode,
  temp/working operand registers, RF with per-slot precisions, mode and
  status registers with latching exception bits, flow-through and
  pipelined operation timing, save-state sequence, master/slave compare
  and halt, CDA/DRDY/DERR/EXCP protocol outputs.
- `scripts/generate_oracle.py` — the external reference model: exact
  rational arithmetic (`fractions.Fraction`) over decoded register
  words, the full transaction-level bus simulation, and the Table
  transcription self-check (`--check-table`, 40+ datasheet tables).
- `scripts/generate_alu_vectors.py` + `tb/tb_am29027_alu_driver.cpp` —
  the ALU differential: seeded, boundary-biased random stimulus covering
  both families, all format pairs, mixed precisions, all sign-change
  fields per Table 9/10, all rounding modes, with per-CO triage output.
- `tb/tb_top.sv` + `tb/tb_am29027_driver.cpp` — the bus lockstep: the
  oracle's protocol-aware transaction stream replayed cycle by cycle
  through the pipeline model, every registered output compared.
- `formal/` — SBY tasks (see Known limits: the formal gate is currently
  blocked by a toolchain gap, not by a proof failure).

## Verification results

### ALU differential (primary arithmetic gate)

External-oracle differential, zero failures across the final sweep. The
stimulus randomizes every functional sign-change field (Table 9/10
value-operation fields on F'=P, Compare, Max, Min, MAC, Reciprocal
Seed — both families), not only the directed Table 9 combinations:

| config | cases | result |
| --- | --- | --- |
| full mix (all fields random), seeds 0x29027/A271/29028/29029 + E282 x50k | 130,000 (+350,000 historical directed-row sweep) | 0 failures |
| integer-only (IF=1), seeds B280/B281/B282 | 60,000 | 0 failures |
| config dimensions (plain/double/sign0 splits), seeds C275/D281 + combined-flags C275 | 75,000 (+120,000 historical) | 0 failures |
| directed boundary sweep (constants, halfway mantissas, exponents at emin/emax±1, specials) | included per seed | 0 failures |

The differential found and drove out, among others: the Table 6 output
sign block application, Table 10 X-field gating (including the int
F'=P input block and the T X-marking for the scale operations),
compare raw-operand semantics and affine/projective infinity rules,
the mul reserved-operand delivery (inf x finite), IBM stored-
characteristic preservation on BS cancelled zeros, the IBM BU-High
unmasked characteristic wrap, IEEE SU flush inexactness, DEC SAT and
rounding-carry-into-overflow delivery, denormal seed exponents,
single-int sign extension, and the IBM SP rounding-carry width.

### Bus lockstep (protocol gate)

`scripts/run_sim.sh` stage 2: 2,740 transaction cases / 28,041 output
checks against the oracle's cycle-accurate bus model. **TEST PASSED —
0 failures.** The last residual (case 2047: a flags read after a
write-status/dreqt0 dummy-op retime returned 0 instead of 0x40) took
four coordinated fixes, all aligning both models to the same Table
9/10 contract:

1. RTL int input sign-block gating: CO 00000 (F=P) was missing from
   P's value-operation set {0,1,3,4,5} (`src/amd_am29027_alu.sv`).
2. Oracle FP input sign-block sets widened to the RTL's Table 10
   marking (P value-op at CO 0/3/10 — F'=P, Compare, Reciprocal Seed;
   the T set unchanged: T passes raw for the scale/convert/round/seed
   operations) (`scripts/generate_oracle.py`).
3. RTL write-status/dreqt0 dummy retime: the completion tail erased
   the retime when both landed on one edge; the tail now mirrors the
   oracle's ordering (completion → pending-start temp commits → retime
   replaces the op with the transferred I) (`src/amd_am29027.sv`,
   `ws_retime`).
4. Differential stimulus: functional sign fields were pinned to Table
   9's directed rows, which is how the divergences above escaped the
   350k-case sweep; the generator now randomizes them
   (`scripts/generate_alu_vectors.py` SIGN_COMBOS).

### Formal

`formal/amd_am29027.sby` (bmc depth 20, cover depth 12) targets the
pipeline control registers. **Status: the Yosys elaboration of the
sv2v-converted sources completes cleanly — the remaining gap is BMC
runtime, not a proof failure.** The RTL is SystemVerilog; sv2v v0.0.13
converts it to Verilog-2005. Two frontend blockers were fixed: the
pipeline's zero-argument helper functions were refactored to
pure-argument form (sv2v rewrites a zero-argument call as a
constant-argument call, which Yosys constant-evaluates against module
signals and rejects), and the pipe/RF unpacked arrays became packed
multidimensional vectors (sv2v's always_comb expansion emitted
whole-unpacked-array sensitivity items, which Verilog-2005 `@(...)`
cannot carry). With both fixes the full chain
(`read_verilog; hierarchy; proc; opt; check -assert; stat`) completes
in one container run: 0 errors, ~26,500 s wall (93% in proc_mux),
~19.8 GB peak — so the bmc itself is feasible but was not driven to
completion inside this work package. The arithmetic verification
burden is carried by the ALU differential above, which exercises the
datapath far deeper than a depth-20 BMC could.

### Synthesis

`scripts/run_synth.sh`: sv2v-converted sources through Yosys
(`hierarchy; proc; opt; check -assert; stat`). **Status: the chain
completes with 0 errors (~7.4 h wall in the container, proc-dominated);
logic mapping (abc) is not attempted — the multiplier array /
-noabc caveat from the testplan still applies.** The RTL avoids
initial blocks, delays and latches by construction and passes
`verilator --lint-only -Wall`.

### Lint

`verilator --lint-only -Wall` clean on pkg + alu + pipeline.

## Assumption ledger (behavior not pinned by the datasheet)

Each entry is marked `ASSUMPTION:` in the RTL and cross-referenced in
`../spec/spec.md`:

1. Internal datapath width: 3200-bit alignment window (full exponent
   span), 118-bit normalized fraction, 62-bit decoded operand fraction.
   The datasheet specifies double-precision internal operation with
   unspecified guard width (Appendix C documents the IBM-mode guard
   count only).
2. Reciprocal Seed mantissa: binary formats seed = 2^-E with the stored
   unbiased exponent convention (emin for denormals); IBM seed =
   floor(16/ceil(m)) x 16^(-E-1).
3. Gradual underflow truncation: a denormal fraction that rounds up out
   of the denormal range wraps to a zero field (no carry to min normal).
4. DEC rounding-carry-into-overflow: re-checked after fraction rounding,
   delivering the SAT clamp or the reserved operand.
5. IBM BU-High underflow: characteristic+128 delivered unmasked (may
   wrap across the field into the register's high bits).
6. Compare of two infinities: affine like-sign (post-input-block)
   delivers an infinity of P's sign; everything else the invalid quiet
   NaN; the comparison flags read the raw operands; R set, no I.
7. inf x finite (IEEE): unsuitable-operand reserved delivery rather
   than an infinity (mul_core rule; only inf x inf and 0 x inf have
   IEEE-style results).
8. Scale-by-Q unsuitable scale factors (NaN/inf/reserved Q) deliver
   zero with I (+R for NaN/reserved); a zero Q is a plain zero exponent.
9. Integer single results are sign-extended across the full register
   word (the reference model's two's-complement convention).
10. dt0-only operand writes leave the LSB half undefined; the models
    repeat the MSB half for the Write-Operands-R,S request and keep
    stale bits for the single-register writes.

## Known limits

- Formal/synthesis: the Yosys elaboration/stat chain on the
  sv2v-converted design completes with 0 errors but takes ~7.4 h
  in-container (proc-dominated); logic mapping (abc) and the bmc were
  not run (documented runtime limits, not proof failures).
- The master/slave compare (MSERR) logic is modeled at the register
  level; no silicon-correlation exists.
- Funnel shift and shifts beyond the 64-bit window follow the
  datasheet's length-from-LSBs convention; no software vector set
  exists for the Am29027 to cross-check end-to-end op sequences (the
  device was never assigned a public test suite).

## Reproduction

```
sh scripts/run_all.sh            # table check + lint + sim (see limits)
sh scripts/run_sim.sh            # ALU differential + lockstep
sh scripts/run_formal.sh         # blocked: see Formal above
sh scripts/run_synth.sh          # blocked: see Synthesis above
python3 scripts/generate_oracle.py --check-table
```

The ALU differential standalone (fast loop during debugging):

```
python3 scripts/generate_alu_vectors.py --count 20000 --seed 0xA271 \
  > /tmp/v.txt
# replay through the Verilator ALU driver; expect TEST PASSED
```
