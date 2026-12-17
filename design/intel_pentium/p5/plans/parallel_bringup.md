# P5 parallel bring-up for issue #414

## Batch 6

Start four separate sessions from the same plan commit. If only two slots
are available, start Sol 1 and Sol 2. Neither needs the other’s patch.
At adad31b, the [verified disk replay](../report/final_report.md#pc-dos-disk-path)
ends after 1,423,349 retirements and 1,328,487 transfers. DOS launched
Doom. Only the first instruction below has stopped the RTL. Later rows
describe reference execution. Gameplay remains unverified.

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

Only Luna 2 may edit tb/oracle.py. Only Sol 1 and Sol 2 may edit
src/p5_scalar.sv. Keep their changes local to the specified operations,
without reformatting shared expressions. Leave src/p5_decode.sv unchanged
unless Sol 1 demonstrates a prefixed store decoder bug. Report any
other decoder findings to Astra with a minimal case.

### Sol 1 — Protected ES immediate stores

Branch sol/p5-es-immediate-store. Own the ES store datapath, ES bounds
and admission near es_ax_store in src/p5_scalar.sv, plus new
tb/*protected_es_store* files. Reproduce the confirmed unsupported
instruction at index 1423349, 0018:35F0 (physical 1D8B0h). Bytes
26 C6 07 01 mean MOV byte ptr ES:[BX],01h. ES=0050h and BX=0010h.
The reference writes one byte at 104020h and advances to 0018:35F4.

Build a standalone 16-bit CPL0 synthetic fixture with paging disabled,
distinct nonzero DS, SS and ES bases and an ES base above 1 MiB.
Inspect es_imm, prefixed_imm, mode_stop, es_stop and mem_word. Reuse
existing logic for 26 C6 /0 and the corresponding 26 C7 /0 memory form.
Verify displacement and immediate extraction, including direct disp16,
negative disp8, BP with ES override, offset wrap and a seven-byte
word packet. Check a byte at the limit, the last legal word and an
over-limit word. Reject unsupported encodings without side effects.
Stall the store and check stable address, width and data, no operand
read, exactly one accepted write, preserved flags and registers, and
one retirement. Test real-mode behavior too. Run the protected MOVSW
and word RMW suites. Leave TEST and flag logic to Sol 2.

### Sol 2 — Protected immediate TEST and conditional branches

Branch sol/p5-protected-test-imm. Own unprefixed F6/F7 /0 execution,
flags and admission near the start of mode_stop in src/p5_scalar.sv
and new tb/*protected_test_imm* files. Start directly at the TEST in
your synthetic fixture, bypassing any dependency on Sol 1’s store.

At reference index 1423350, 0018:35F4 (physical 1D8B4h), F6 06 EB 11 40
tests byte ptr [11EBh] against 40h. DS=0020h. The byte at 1711Bh is
05h. ZF becomes one and 74 10 jumps to 0018:360Bh (physical 1D8CBh).
At index 1423370, physical 1D8EFh, F7 C6 0F 00 tests SI=5E3Fh
against 000Fh. ZF clears and 74 01 falls through to 1D8F5h.

Establish baseline behavior first. Fix missing protected support for
these byte-memory and word-register families. If already supported,
deliver the regression and evidence. Check both branch outcomes, parity,
sign, zero, cleared CF/OF, preserved unrelated flags and unchanged inputs.
Mask undefined AF. Exercise high and low byte values, signed displacements,
DS and BP-based SS addressing with distinct bases and bounds, and
different registers. Check exactly one stalled operand read for memory,
none for register, no writes and precise unsupported stops. Keep other
F6/F7 group operations unchanged. Run protected SS CMP and word RMW
regressions. Leave ES operations to Sol 1.

### Luna 1 — Immediate packet proofs

Branch luna/p5-immediate-packets. Own new formal/p5_imm_packet* files
and scripts/run_imm_packet_formal.sh only. Use the #470 proof as a
pattern for standalone Yosys checks against production p5_decode.
Cover memory 26 C6 /0 and 26 C7 /0 and unprefixed F6 /0 and F7 /0
TEST in memory and register modes. Derive expected lengths, PC,
displacement and little-endian immediate positions independently.
Quantify over legal r/m forms, displacements and immediates. Check
contiguous and gapped input, byte acceptance, stable output under
backpressure and exactly one required completion per legal packet
under a documented bounded schedule. Include illegal C6/C7 extensions
without treating other valid F6/F7 group functions as invalid TESTs.

Require reachable witnesses for 26 C6 07 01, F6 06 EB 11 40,
F7 C6 0F 00, a negative disp8 and a seven-byte prefixed C7 packet.
Show sensitivity to a dropped packet and a wrong immediate length
using temporary decoder copies. Document assumptions and proof limits.
If a production defect appears, send the smallest counterexample and
keep the failing check reproducible without modifying shared RTL.

### Luna 2 — Capture instruction bytes during reference recording

Branch luna/p5-archive-window. Own optional reference recording and
window handling in tb/oracle.py, new tb/test_archive_window.py and
tb/README_archive_window.md. Today --record-reference and a bounded
instruction window require separate guest runs. Allow --record-reference
with --window-start N --window-count K in one pass. Keep --explore
separate. Preserve default behavior, archive formats and existing callers.

Write the existing disk.window.jsonl format for the requested interval
of retired rows, with pre-execution bytes, register snapshots and ordered
accesses. Preserve grouped REP and interrupt ownership. Leave archive
termination unchanged when the requested window ends. Handle early
stops, empty intersections, invalid arguments and stale files explicitly.
Keep memory bounded. Check byte-for-byte equality of the archive with
and without this option and window equivalence to --explore on synthetic
fixtures. Prove compatibility with diagnose_replay.py --window-jsonl.
Run existing oracle window, trace replay, diagnostic and confirmation
tests. Document a real command using budget 1501890, start 1423349
and count 32. Do not edit the default checkpoint or require guest media.

### Astra integration

Merge Sol 1 and Sol 2 in order, review overlapping admission logic,
then rerun both directed suites, both formal suites and firmware tests.
Compare Luna 2’s archive with the existing recording and inspect the
joined window. Use the [confirmation workflow](../tb/README_confirm_replay.md)
on the real disk. Advance the checkpoint only after an exact replay
passes all checks. Keep subsequent reference rows separate from RTL results.

## Completed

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
