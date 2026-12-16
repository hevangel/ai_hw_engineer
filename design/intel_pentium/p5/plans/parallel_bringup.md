# Parallel DOS/16M work for issue #414

Start each task from the latest `design/pentium-p5` in a separate
worktree. Work under `design/intel_pentium/p5`. Follow the repository
instructions and README. Open a PR against `design/pentium-p5` with
the test commands, results and remaining limitations. Keep ROMs, disk
images, traces and generated builds out of Git.

## Sol — protected-mode stack comparison

Implement the instruction at 0018:126A (physical 1951Ah). The bytes
`36 83 7F 02 00` encode CMP word SS:[BX+2],0. The existing decode and
real-mode path already handle this form. Check the protected-mode
admission and address checks against Intel 241430-004. The reference
reads 0001h at physical 17406h, clears ZF, and continues at 0018:126F.
The following sequence includes CLI, JZ, STI, SHR AX,9 and AND AX,1.
Check whether protected mode admits that AND and cover it if needed.

Own `src/p5_scalar.sv` and separate new test files. Exercise unequal
DS and SS bases, sign extension, equality, signed overflow, a stalled
read, and a word crossing the stack limit. Compare flags, ensure CMP
never writes memory, and keep unsupported forms blocked. Run the
firmware suite without a disk. Leave the shared disk stop to integration.

## Luna — reproducible DOS/16M reference runs

Add an optional bounded exploration mode to `tb/oracle.py` with separate
tests. Keep default traces, the disk stop and the RTL unchanged. Allow
an instruction budget beyond 1,500,000 and a separate output directory.
Record a short window of CS:IP, physical PC, instruction bytes and data
accesses around a requested retirement. Distinguish budget exhaustion,
an unsupported reference operation and a reached checkpoint. Avoid
retaining the entire trace in memory for a window-only run.

Use synthetic fixtures for repeated PCs, exact window boundaries and
a cross-selector interrupt. With external media available, verify the
INT 21h at 0018:272A after 1,501,867 instructions, the three frame
writes and the first handler instruction at 0070:0C9E. Document a
reproducible command. Leave the default scalar runner unchanged.

## Integration

Maintain the scalar bench, default disk checkpoint and reports. Replay
both changes, compare against the existing trace and advance the stop
only after a verified RTL replay. The current baseline is 1,395,995
retirements and 1,240,710 data transfers.

## Completed

- Sol’s word shifts merged in PR #456. Run `tb/run_word_shifts.sh`.
- Luna’s protected interrupt oracle merged in PR #457. Run
  `python3 -m unittest discover -s tb -p test_protected_interrupt.py`.
  The scalar suite checks the RTL round trip in `cross_gate`.
