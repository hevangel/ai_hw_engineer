# P5 parallel bring-up for issue #414

## Batch 7

Start four independent sessions at the commit introducing this plan.
With two slots, prioritize Sol 1 and Luna 2. The [8506bc3 checkpoint](../report/final_report.md#pc-dos-disk-path)
matches 1,436,869 retirements and 1,393,555 transfers. DOS launches Doom.
The ADD below is the confirmed stop. Later rows come from the reference
archive and still need RTL replay. Gameplay remains unverified.

### Shared instructions

Work on hevangel/ai_hw_engineer issue #414. Fetch origin and create the
assigned branch from origin/design/pentium-p5 in your own checkout.
Read AGENTS.md, the P5 README, specification and relevant plans. Paths
below are relative to design/intel_pentium/p5. Use Intel 241430-004
and the existing P5 design. Keep changes specific to your assignment.
Use synthetic fixtures so your tests run without ROMs, disk or archive.
Keep generated files and guest data out of Git. Leave the shared bench,
default runners, checkpoint, reports and this plan to Astra.

Run your new tests, relevant regressions and git diff --check. Commit,
push your branch and open a PR targeting design/pentium-p5 referencing
#414. Return the PR URL, SHA, commands, results, skipped tests and gaps.
Do not merge. If you find an unrelated bug, include a minimal reproducer
in your report. Do not weaken any checks or special-case guest addresses.

Only Sol 1 and Sol 2 may edit src/p5_scalar.sv. Keep their changes
local to the assigned operations. Avoid reformatting shared expressions.
Leave src/p5_decode.sv, src/p5_ea16.sv, tb/oracle.py, the ATA models and
the replay tools unchanged. Report any defects there with a reproducer.
Use the existing 16-bit CPL 0 subset with paging disabled.

### Sol 1 — Protected ADD with a signed immediate

Branch sol/p5-add-imm8-memory. Own unprefixed 83 /0 memory arithmetic
in src/p5_scalar.sv and new tb/*protected_add_imm8* files. Put admission
by the existing 83 /5 memory term. Reproduce the current stop before
changing RTL. Use SS base 15F30h, BP=153Eh, AX=00A8h and distinct DS.

| Index | Physical PC | Bytes | Reference behavior |
|---|---|---|---|
| 1436869 | 1D957h | 83 46 E8 08 | ADD word ptr [BP-18h],08h reads 0080h at 17456h and writes 0088h |
| 1436870 | 1D95Bh | 39 46 E8 | CMP [BP-18h],AX rereads 0088h and sets CF |
| 1436871 | 1D95Eh | 77 03 | JA falls through to 1D960h |
| 1436872 | 1D960h | E9 A0 FD | JMP reaches 1D703h |

Reuse the paired arithmetic path. Audit mode_stop, add_write, operand
selection, sign extension and DS/SS bounds. Exercise direct disp16,
BP and non-BP forms, negative disp8, imm8 values 7Fh, 80h and FFh,
carry, negative additions, signed overflow, zero,
parity, AF and SF. Compare every defined flag with an independent model.
Vary AX to test above, equal and below comparisons. Check the last legal word and
a crossing word. Stall reads and writes independently, check stable
requests, one accepted pair, no early retirement or state change, and
no transfer on a bounds stop. Preserve register, ADC, SUB, CMP and
prefixed behavior. Run the word RMW, SS CMP and immediate TEST suites.

### Sol 2 — Protected LEA and DOS stack arguments

Branch sol/p5-protected-lea. Own only LEA admission and execution in
src/p5_scalar.sv and new tb/*protected_lea* files. Put any admission
term near 8C at the end of mode_stop. The decoder and offset calculation
already exist. Establish baseline behavior independently of Sol 1.

Start the synthetic fixture at reference index 1501846, 0018:1A97
(physical 1BD57h). BP=14EAh, SP=14D2h, SS base=15F30h. Execute
8D 46 EA 50 8D 46 F2 50 50. The LEAs set AX to 14D4h then 14DCh.
The three PUSH AX writes are 14D4h at 17400h, 14DCh at 173FEh and
14DCh at 173FCh. SP finishes at 14CCh. Stop before the CALL at 1BD60h.

Implement missing protected 8D /r memory-address forms. Verify that
LEA returns the wrapped offset without adding segment bases, checking
data limits or issuing a data request. Exercise all 16-bit addressing
combinations, direct disp16, signed disp8, wrap, source/destination
aliasing, preserved upper register halves and flags. Check that mod=11
stays rejected. Stall each PUSH, checking ordered writes and precise SP.
Preserve real-mode behavior. If already supported, deliver the regression
and report the evidence. Run the memory PUSH and word RMW suites.

### Luna 1 — Bounded decoder and offset proofs

Branch luna/p5-add-lea-proof. Own new formal/p5_add_lea* files and
scripts/run_add_lea_formal.sh only. Build a standalone Yosys harness
using production p5_decode and p5_ea16. Follow #470 and #474. Independently
model the 16-bit ModR/M encoding for unprefixed 83 /0 and 8D /r.

Quantify over memory modes, r/m, displacements, immediate values and LEA
destinations. Check PC, length, byte order, immediate position after the
displacement, BP default SS versus direct DS and offset wrap. Include
register ADD and rejected register LEA. Exercise continuous and gapped
input plus backpressure. Require exactly one completion by a documented
deadline, stable stalled output and no early packet. Separate decoder
and address-unit guarantees from scalar execution, flags and bus behavior.

Require witnesses for 83 46 E8 08, 8D 46 EA, 8D 46 F2, direct disp16,
negative imm8 and wrap. Show counterexamples for a dropped packet and
wrong displacement or length in temporary copies. Document assumptions,
bounds, proof commands and coverage. If a production defect appears,
report a minimal counterexample without changing production RTL.

### Luna 2 — Derive ATA totals from replay archives

Branch luna/p5-ata-replay-audit. Own new tb/audit_ata_replay.py,
tb/test_audit_ata_replay.py and tb/README_ata_replay.md. Batch 6
found stale final ATA totals only after an expensive exact replay.
Build a standalone streaming Python CLI to predict the totals for an
N-retirement prefix before rebuilding the bench. Accept an archive
directory and a zero-based exclusive retirement count. Emit concise
text and machine-readable JSON. No disk image or ROM should be needed.

Read tb/ata.svh, tb/ata.py, tb/oracle.py and tb/tb_scalar.sv. Decode
task-file OUT events in order, including resets, IDENTIFY and CHS
reads. Report command index, CHS, sector count, requested blocks,
expected PIO words and any incomplete command at the cutoff. Separate
requested totals from observed transfers. REP INSW is grouped and its
port events can be absent. Use ordered memory evidence where reliable,
and label uncertainty explicitly. Never count arbitrary RAM writes
as disk data. Validate malformed input, unexpected commands, geometry,
premature EOF and prefix boundaries. Preserve strict bench assertions.

Test with synthetic traces including one IDENTIFY, multiple reads,
a track crossing, partial transfer and cutoff immediately before and
after a command. Document commands for Astra to compare these reference
prefixes. The last row gives requested totals from task-file writes.

| Retirements | CHS reads | Blocks including IDENTIFY | Expected PIO words |
|---|---:|---:|---:|
| 1423349 | 43 | 431 | 110336 |
| 1436869 | 45 | 463 | 118528 |
| 1501890 | 54 | 607 | 155392 |

The first two new reads occur at 1425539 and 1432248, each for 16
sectors at CHS 50/3/3 and 51/0/2 respectively. Treat these values as
validation examples. Derive all output from input. Run existing ATA,
trace replay and confirmation tests. Do not auto-edit expected counts.

### Astra integration

Integrate Sol 1 then Sol 2, review the scalar diff and run both new
suites plus protected and firmware regressions. Run Luna 1’s proofs.
Compare Luna 2’s output with the known prefixes and the next candidate.
Use the long archive, a matching instruction window and strict exact
replay before advancing the checkpoint. Verify repeated PCs by index.
Keep a failed prefix with extra memory requests distinct from a pass.
Extend the reference archive if execution reaches its end.

## Completed

- Batch 6 integrated TEST regressions (#471), ES stores (#472), archive
  windows (#473) and immediate proofs (#474). Integration fixed Group 3
  overfetch and data descriptor privilege checks.
  [Original assignments](https://github.com/hevangel/ai_hw_engineer/blob/6928c79900741edd027425c104b6f28d89b12126/design/intel_pentium/p5/plans/parallel_bringup.md).

- Batch 5 integrated word ADD/SUB (#467), single MOVSW (#468),
  replay confirmation (#469) and decode/address proofs (#470).
  [Original assignments](https://github.com/hevangel/ai_hw_engineer/blob/adad31b/design/intel_pentium/p5/plans/parallel_bringup.md).

- Luna delivered [replay diagnostics](../tb/README_replay_diagnostics.md) in #466.
- Sol delivered protected OR and the machine status word regression in #465. Run `tb/run_protected_or_lmsw.sh`.

- Sol delivered the protected memory PUSH and stack helper in #463. Run `tb/run_protected_memory_push.sh`.
- Luna delivered reusable trace archives and prefix export in #464. The [disk replay](../report/final_report.md#reusable-disk-replay) matched the existing RTL checkpoint.

- Sol added word shifts in #456 and protected SS comparisons in #460.
- Luna added interrupt entry in #457 and bounded trace windows in #462.
- The [README](../README.md) lists standalone tests and trace commands.
