# P5 parallel bring-up for issue #414

Sol and Luna completed these assignments in #465 and #466. The prompts below refer
to the original `f5bc29d` baseline of 1,397,641 retirements and 1,242,316
transfers. See the [test report](../report/final_report.md) for the
integrated result.

## Sol — protected OR and machine status word

```text
You are Sol on hevangel/ai_hw_engineer issue #414. Fetch origin and
create sol/p5-protected-or-lmsw from origin/design/pentium-p5 in your
own worktree. Read AGENTS.md and the README, spec and plans under
design/intel_pentium/p5. Work there.

Fix the DOS/16M stop at 0018:143B, physical 196EBh. The bytes are
0C 01 0F 01 F0 C3 (OR AL,01h, LMSW AX, RET). Check protected-mode
admission and reuse the existing byte ALU. Verify the sequence against
Intel 241430-004. The reference changes AX from 0010h to 0011h, reads
1BEDh at physical 17406h on RET and resumes at 0018:1BED with SP=14D8h.
Follow the next CALL, PUSH CS and CALL through entry at 0018:0D80.
Implement any missing forms in this sequence using general x86 behavior.

Own src/p5_scalar.sv, src/p5_decode.sv if needed and new standalone tests.
Use a synthetic ring-zero fixture with nonzero stack base. Test zero,
sign and parity results, cleared CF/OF, preserved upper EAX and unrelated
flags, and ignore undefined AF after OR. Verify LMSW changes only the
permitted low CR0 bits, cannot clear PE once set and preserves flags.
Test a stalled return read, SP and the ordered stack transfers. Keep
unsupported forms blocked. Run both protected stack test scripts, the
firmware suite with P5_DISK unset if ROMs exist, and decoder formal if
changed. Leave the oracle, shared bench and disk checkpoint to Astra.

Commit and push your branch. Open a PR against design/pentium-p5
referencing #414. Report the URL, commit, tests and remaining gaps.
Keep guest media, traces and generated builds out of Git.
```

## Luna — diagnose the first replay failure

```text
You are Luna on hevangel/ai_hw_engineer issue #414. Fetch origin and
create luna/p5-replay-diagnostics from origin/design/pentium-p5 in
your own worktree. Read AGENTS.md and the README, spec and plans under
design/intel_pentium/p5. Work there.

Build a standalone Python tool that turns an existing Verilator failure
log and a reference archive from PR #464 into a short diagnostic report.
Use new files only under tb/ and a separate usage note. Read the formats
in tb_scalar.sv, oracle.py and export_trace_prefix.py. Leave those files,
the default runner, RTL and checkpoints unchanged.

Accept a zero-based retirement index or parse the first failing disk
step from a log. For logs with only a PC, list candidate indices and
require explicit selection when ambiguous. Stream a configurable window
around the failure without rerunning Unicorn or loading the whole trace.
Show pre/post CS:IP, physical PC, opcode, register and flag changes,
defined flag mask and ordered memory accesses. Keep observed RTL values
separate from expected values. Mark missing information unknown.
The trace contains only the opcode. Accept matching window JSONL from
PR #462 for full bytes and validate index and PC before joining.

Test repeated PCs, row zero, terminal stops, grouped REP, masked flags,
malformed inputs and mismatched windows with synthetic fixtures. With
the long archive available, check index 1397641 at 0018:143B, PC 196EBh,
opcode 0Ch. AX changes from 0010h to 0011h. Two rows later RET reads
1BEDh at 17406h. Document the exact command and include synthetic output.

Commit and push your branch. Open a PR against design/pentium-p5
referencing #414. Report the URL, commit, tests and remaining gaps.
Keep guest media, logs, traces and generated builds out of Git.
```

## Integration

Astra owns the shared scalar bench, default oracle checkpoint, disk replay
and report. Replay Sol's RTL against the long archive, use Luna's tool
to inspect the first failure and verify the new stop against an exported
prefix before advancing the default checkpoint.

## Completed

- Luna delivered [replay diagnostics](../tb/README_replay_diagnostics.md) in #466.
- Sol delivered protected OR and the machine status word regression in #465. Run `tb/run_protected_or_lmsw.sh`.

- Sol delivered the protected memory PUSH and stack helper in #463. Run `tb/run_protected_memory_push.sh`.
- Luna delivered reusable trace archives and prefix export in #464. The [disk replay](../report/final_report.md#reusable-disk-replay) matched the existing RTL checkpoint.

- Sol added word shifts in #456 and protected SS comparisons in #460.
- Luna added interrupt entry in #457 and bounded trace windows in #462.
- The [README](../README.md) lists standalone tests and trace commands.
