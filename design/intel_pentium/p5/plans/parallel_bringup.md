# P5 parallel bring-up for issue #414

## Batch 5

Run all four sessions concurrently. With two slots, start Sol 1 and Luna 2.
The [verified checkpoint](../report/final_report.md) at 9ed106f matches
1,422,902 retirements and 1,328,132 transfers. DOS has launched Doom.
Only the first ADD is a confirmed RTL stop. Later instructions below come
from the reference archive. Gameplay remains unverified.

### Shared instructions

Work on hevangel/ai_hw_engineer issue #414. Fetch origin and create the
assigned branch from origin/design/pentium-p5 in your own checkout.
Read AGENTS.md, the P5 README, specification and relevant plans. Paths
below are relative to design/intel_pentium/p5. Use Intel 241430-004
and the existing P5 design. Keep changes specific to your assignment.
Use synthetic fixtures so your tests run without ROMs, disk or archive.
Keep generated files and guest data out of Git. Leave the shared bench,
oracle, default runners, checkpoint, reports and this plan to Astra.

Run your new tests, relevant regressions and git diff --check. Commit,
push your branch and open a PR targeting design/pentium-p5 referencing
#414. Return the PR URL, SHA, commands, results, skipped tests and gaps.
Do not merge. If you find an unrelated bug, include a minimal reproducer
in your report. Do not weaken any checks or special-case guest addresses.

### Sol 1 — Protected word ADD and SUB

Branch sol/p5-protected-word-rmw. Own arithmetic changes in
src/p5_scalar.sv and new tb/*protected_word_rmw* files. Add protected
admission near the existing arithmetic terms at the start of mode_stop.
Leave string operations and the end of that expression to Sol 2.

Reproduce 0018:3AD8 (physical 1DD98h) in a synthetic 16-bit CPL0 fixture
with paging off and distinct nonzero SS and DS bases. With SI=0030h,
check these ordered word reads and writes from the reference.

| Bytes | Operation | Physical | Before | After |
|---|---|---|---|---|
| 01 76 06 | ADD [BP+6],SI | 1741Ch | 0080h | 00B0h |
| 01 36 D0 11 | ADD [11D0h],SI | 17100h | 2380h | 23B0h |
| 29 76 08 | SUB [BP+8],SI | 1741Eh | 0030h | 0000h |

Verify ZF and JNZ fall-through, then exercise ADD [11D0h],AX.
Reuse the existing paired memory datapath. Audit DS and SS checks for
both bytes before any transfer. Keep unsupported forms blocked. Test
other registers, signed displacements, carry, borrow, signed overflow,
AF, PF, SF, ZF, preserved state, last legal word and over-limit stops.
Stall reads and writes independently and prove one retirement per pair.
Use an independent model. Run the protected SS CMP, memory PUSH and
OR/LMSW scripts plus scalar regressions where available.

### Sol 2 — Protected single MOVSW

Branch sol/p5-protected-movsw. Own single-copy logic in src/p5_scalar.sv
and new tb/*protected_movsw* files. Put any new admission term at the
end of mode_stop near the final 80h check. Leave arithmetic and shared
EA logic unchanged. Keep the diff local to simplify integration.

Reproduce four consecutive unprefixed A5 instructions starting at
reference index 1422948, 0018:345F (physical 1D71Fh). DS=0008h,
ES=0020h, SI=0080h, DI=11E4h, DF=0. The reference copies words
5E3Fh, 0000h, 9A00h, 05E4h from 100090h through 100097h to
17114h through 1711Bh. Final SI=0088h and DI=11ECh.

First show what happens on the baseline using a synthetic protected
fixture. Fix any missing admission, bounds or execution behavior for
single MOVSW using the existing string datapath. Verify DS source,
ES destination, ordered read then write, independent stalls, one
retirement per instruction, unchanged CX and flags, and direction and
16-bit index wrap within the supported subset. Check the last legal
word and reject out-of-range source or destination before side effects.
Keep unsupported variants blocked. Preserve real-mode, REP and wide
copy behavior. Run protected regressions and scalar tests where available.

### Luna 1 — Decode and address proofs

Branch luna/p5-word-ea-proof. Own new formal/p5_word_ea* files and
scripts/run_word_ea_formal.sh only. Build a standalone Yosys proof
and reachable examples for p5_decode and p5_ea16. Study the existing
word decoder properties and actual scalar operand wiring. Document the
boundary between proven modules and any harness wiring.

Cover 01 /r and 29 /r for every memory ModR/M combination. Check packet
PC, length, operand bytes, gaps in byte_valid and stable output under
backpressure. Distinguish register mode from memory. Independently
derive each 16-bit effective address, signed disp8, disp16, direct
[disp16], BP default SS versus DS, offset wrap before base addition
and final address. Include reachable witnesses for all three Sol 1
encodings, negative displacement and wrap. Avoid vacuous assumptions.
Report proof bounds, assumptions and coverage. Demonstrate the checks
catch a deliberately wrong segment or displacement in a temporary copy.
If a real failure surfaces, isolate it and report it without editing RTL.

### Luna 2 — Replay and confirm the next stop

Branch luna/p5-confirm-replay. Own new tb/confirm_replay.py,
tb/test_confirm_replay.py and tb/README_confirm_replay.md. Build an
opt-in CLI around export_trace_prefix.py, diagnose_replay.py and an
already built Vtb_scalar. Follow the README replay layout. Accept
archive, bench, disk, output directory and retirement budget. Use
isolated fresh directories, preserve logs and emit a compact JSON result.

Run a long exported prefix. Only consider a first failure with retire=0,
unsupported=1 and matching reference step, PC and opcode as a candidate.
Export exactly N retirements for failing zero-based step N and rerun
the same bench. Confirm only on clean exit with the expected PASS disk
count, stop PC and opcode. Keep clean budget completion distinct from
a confirmed stop. Fail closed on discrepancies, earlier memory errors,
timeouts, malformed logs, stale output or final disk assertion failures.
Never edit the expected checkpoint or suppress bench checks.

Test with tiny synthetic archives and a fake executable, including
repeated PCs, off-by-one errors, mismatched PASS and nonzero exits.
Run existing trace replay and diagnostic tests. Document a real command
for Astra to reproduce 1422902 / 1DD98h / 01h from the longer archive.

## Integration

Astra will run both Luna tools, integrate Sol 1 then Sol 2, reconcile
any overlapping scalar edits, rerun both new suites and existing checks,
and verify the first remaining mismatch on the real disk. Advance the
checkpoint only after strict replay passes. Keep reference-only progress
separate from RTL results.

## Completed

- Luna delivered [replay diagnostics](../tb/README_replay_diagnostics.md) in #466.
- Sol delivered protected OR and the machine status word regression in #465. Run `tb/run_protected_or_lmsw.sh`.

- Sol delivered the protected memory PUSH and stack helper in #463. Run `tb/run_protected_memory_push.sh`.
- Luna delivered reusable trace archives and prefix export in #464. The [disk replay](../report/final_report.md#reusable-disk-replay) matched the existing RTL checkpoint.

- Sol added word shifts in #456 and protected SS comparisons in #460.
- Luna added interrupt entry in #457 and bounded trace windows in #462.
- The [README](../README.md) lists standalone tests and trace commands.
