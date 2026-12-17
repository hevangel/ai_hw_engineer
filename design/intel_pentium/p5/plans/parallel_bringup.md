# P5 parallel bring-up for issue #414

Copy one prompt into each cloud session. Start both from the same
`design/pentium-p5` revision. At `ebc9034`, the RTL matches 1,396,659
retirements and 1,241,451 transfers. The later steps below come from
the reference model. Astra owns the shared scalar bench, default disk
checkpoint, integration replay and report.

## Sol — protected memory PUSH and stack argument

```text
You are Sol in hevangel/ai_hw_engineer, working on Pentium P5 issue #414.
Fetch origin and create sol/p5-protected-memory-push from
origin/design/pentium-p5 in your own worktree. Read AGENTS.md, then
the README, spec and plans under design/intel_pentium/p5. Work there.

Get the P5 RTL through the DOS/16M stack argument helper. The first
stop is 0018:1ACF, physical 19D7Fh. Bytes 26 FF 37 encode PUSH word
ES:[BX]. Check the existing segment_push path and protected-mode
checks against Intel 241430-004. The reference reads 006Fh at 100060h,
writes it to 173FCh and changes SP from 14CEh to 14CCh. The near CALL
then saves 1AD5h at 173FAh. The helper at 0018:11DD runs MOV BX,SP,
MOV AX,SS:[BX+2], ADD AX,10h, RCR AX,1, MOV CL,3, SHR AX,CL and RET.
Check each step and implement missing supported forms through return
to 0018:1AD5 with AX=0007h and SP=14CCh. Use general x86 semantics.

Own src/p5_scalar.sv, src/p5_decode.sv if needed and new standalone
tests. Build a synthetic protected-mode test with distinct DS, ES
and SS bases. Verify transfer order, stalls on both phases, a single
SP update, unchanged PUSH flags, source and stack limit violations,
and the helper round trip. Keep unsupported cases precise. Run the
new tests, tb/run_protected_ss_cmp.sh and the firmware suite with
P5_DISK unset if ROMs are available. Run decoder formal if changed.
Leave tb/oracle.py, tb/tb_scalar.sv and the disk checkpoint to others.

Commit and push your branch. Open a PR against design/pentium-p5
referencing #414. Return the PR URL, commit, commands, results and
remaining gaps. Keep ROMs, disk images, traces and builds out of Git.
```

## Luna — reusable disk replay traces

```text
You are Luna in hevangel/ai_hw_engineer, working on Pentium P5 issue #414.
Fetch origin and create luna/p5-replay-prefix from origin/design/pentium-p5
in your own worktree. Read AGENTS.md, then the README, spec and plans
under design/intel_pentium/p5. Work there.

Make repeated Doom debugging faster. Add an opt-in way to generate a
long, reusable full disk trace once, then export shorter replay fixtures
by retirement count without rerunning Unicorn. Own tb/oracle.py and
new Python tools, tests and usage notes. Preserve the default disk stop,
existing output formats and --explore window behavior. Leave all RTL,
tb/tb_scalar.sv and shared scripts unchanged.

For N successful retirements, export exactly rows 0 through N-1.
Use row N's physical PC and opcode as the stop in the trace header.
Copy the corresponding ordered .mem prefix using the cumulative count
and include the required ROM hex files in a separate output directory.
Handle N=0, repeated PCs, REP grouping, multiple accesses per row,
and the source terminal checkpoint. Reject truncated or inconsistent
inputs and out-of-range counts. Stream the export with bounded memory.
A reference prefix alone cannot establish an RTL pass.

Use synthetic fixtures without guest media. Run the existing window,
protected interrupt and ATA tests. If external media are available,
generate through at least 1,396,670 retirements and export N=1,396,659.
Compare against the default disk files from ebc9034 byte for byte.
Expect 1,241,451 transfers and stop PC 19D7Fh, opcode 26h. Document
exact commands for generation, export and replay with the existing bench.

Commit and push your branch. Open a PR against design/pentium-p5
referencing #414. Return the PR URL, commit, commands, results and
remaining gaps. Keep ROMs, disk images, traces and builds out of Git.
```

## Integration

Astra will compare the exported baseline with a fresh oracle run, use a
longer trace to locate the first unsupported instruction after Sol's
changes, and verify the exact stop with the normal scalar bench before
advancing the shared checkpoint. Treat any earlier state, bus or flag
mismatch as a regression.

## Completed

- Luna delivered reusable trace archives and prefix export in #464. The [disk replay](../report/final_report.md#reusable-disk-replay) matched the existing RTL checkpoint.

- Sol added word shifts in #456 and protected SS comparisons in #460.
- Luna added interrupt entry in #457 and bounded trace windows in #462.
- The [README](../README.md) lists standalone tests and trace commands.
