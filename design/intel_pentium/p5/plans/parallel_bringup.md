# Parallel DOS/16M work for issue #414

Sol delivered PR #460 and Luna delivered PR #462 against the P5 branch.
The original prompts below document their scopes. See the [README](../README.md)
for the standalone tests and interrupt trace command.

## Sol — protected-mode stack comparison

```text
You are Sol working on Pentium P5 issue #414 in hevangel/ai_hw_engineer.
Fetch origin and create a new branch sol/p5-protected-ss-cmp from
origin/design/pentium-p5 in your own worktree. Read AGENTS.md and the
README, spec and plans under design/intel_pentium/p5. Work there.

Fix the DOS/16M stop at 0018:126A, physical 1951Ah. The bytes
36 83 7F 02 00 encode CMP word SS:[BX+2],0. Check the existing decode,
protected-mode checks and SS address calculation against Intel 241430-004.
The reference reads 0001h at physical 17406h, clears ZF and continues at
0018:126F. Implement general instruction semantics without hardcoding
guest addresses. Check the following CLI, JZ, STI, SHR AX,9 and AND AX,1
sequence and cover protected AND AX,imm16 if needed.

Own src/p5_scalar.sv and new standalone tests. Test different DS and SS
bases, signed immediates, equality, signed overflow, a stalled read and
a word crossing the stack limit. Compare defined flags independently.
Verify CMP never writes memory and unsupported forms still stop.
Run your tests and, with BIOS available, run scripts/run_scalar.sh with
P5_DISK unset. Leave tb/oracle.py, tb/tb_scalar.sv and the disk stop
to Luna and Astra.

Commit and push your branch. Open a PR targeting design/pentium-p5
and reference #414. Keep guest media and generated files out of Git.
Return the PR URL, commit, test commands, results and remaining gaps.
```

## Luna — reproducible DOS/16M reference runs

```text
You are Luna working on Pentium P5 issue #414 in hevangel/ai_hw_engineer.
Fetch origin and create a new branch luna/p5-oracle-window from
origin/design/pentium-p5 in your own worktree. Read AGENTS.md and the
README, spec and plans under design/intel_pentium/p5. Work there.

Add an optional bounded exploration mode to tb/oracle.py and new
standalone Python tests. Allow budgets above 1,500,000 instructions,
a separate output directory and a small window around a requested
retirement index. Document indexing. Include CS:IP, physical PC,
instruction bytes and ordered data accesses. Bound memory use in
window mode. Distinguish reaching a checkpoint, exhausting the budget
and encountering an unsupported reference operation.

Test repeated PCs, exact window boundaries and a cross-selector INT
using synthetic fixtures without guest media. Verify default traces
remain byte-identical. With external media available, reproduce INT 21h
at 0018:272A after 1,501,867 retirements. Check the frame writes of
EFLAGS 202h, CS 18h and return EIP 272Ch, then the first handler
instruction at 0070:0C9E. Report this as reference-model evidence.
Leave RTL, the scalar bench, default disk stop and runner unchanged.

Commit and push your branch. Open a PR targeting design/pentium-p5
and reference #414. Keep guest media and generated files out of Git.
Return the PR URL, commit, test results, remaining gaps and an exact
command Astra can use to reproduce the interrupt window.
```

## Integration

Maintain the scalar bench, default disk checkpoint and reports. Replay
both changes, compare against the existing trace and advance the stop
only after a verified RTL replay. The current baseline is 1,396,659
retirements and 1,241,451 data transfers.

## Completed

- Sol’s word shifts merged in PR #456. Run `tb/run_word_shifts.sh`.
- Luna’s protected interrupt oracle merged in PR #457. Run
  `python3 -m unittest discover -s tb -p test_protected_interrupt.py`.
  The scalar suite checks the RTL round trip in `cross_gate`.
