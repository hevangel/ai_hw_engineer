# Bus arbitration cases

One CPU shares its memory with a second bus master. The master takes the bus with
HOLD (RQ/GT on the 8086 in maximum mode), AHOLD or BOFF#, snoops the lines it needs,
and does one atomic operation on memory. The final memory must hold every update of
both sides.

```sh
bash design/i486_reference/scripts/run_arbitration.sh             # all models
bash design/i486_reference/scripts/run_arbitration.sh ref p5      # some of them
ARB_DESIGN_ROOT=/other/checkout/design bash design/i486_reference/scripts/run_arbitration.sh
```

Models: `8086`, `8088`, `286`, `386dx`, `386sx`, `dlc` and `slc` (Cx486), `ref`
(i486 reference), `486dx` (80486DX pipeline), `cx5x86` and `cx5x86wt`
(Cyrix 5x86, write-back and write-through), `am486`, `cx486` (Cx486DX), `am5x86`, `p5`.

| File | Purpose |
| --- | --- |
| `arb.s` | Locked counters, an `XCHG` spin lock, ordered mailboxes and words at odd addresses |
| `pm.s` | The CPU sets Accessed and Dirty bits while the master changes other bits of the same entry |
| `tss.s` | Task switches and LTR set and clear the Busy bit while the master changes the DPL of the same descriptor |
| `pm286.s`, `tss286.s` | The same for the 80286: Accessed on segment loads, and Busy on JMP, CALL, IRET, LTR and a task gate |
| `pe286.s` | 80286: words for a processor extension, at even and odd addresses |
| `inta.s` | 80286: Ti states between the two INTA cycles |
| `master.svh` | The second master and the final checks |
| `tb86.sv` to `tbp5.sv`, `tbcx5.sv` | One bench for each bus |

What a run detects:

- **A broken lock** loses counts.
- **A stale cache line** shows the second of two ordered writes before the first.
- **A split word** has two unequal bytes.
- **An A, D or B update that is not atomic** undoes the master's change to DPL or AVL.
- **386 family:** a code fetch with `LOCK#` low. **Pentium:** `LOCK#` high, or a
  write-back that no snoop asked for, between a locked read and its write.

Four buses have checks of their own:

- **80286 (`+pe`):** inside a processor-extension word there is no HLDA, and `LOCK#` stays low.
- **386DX (`+split`):** HOLD is granted between the two cycles of a misaligned transfer.
- **Pentium (`+pins`):** an inquiry during a write-back causes no second one, and HLDA
  follows HOLD while BOFF# is low.
- **80486DX pipeline and Cyrix 5x86:** each has a word port with `mem_lock` in place of pins, so the arbiter
  is in the bench. No code fetch runs with `mem_lock` high, and it stays high from a
  locked read to its write.

Each run also makes an `INC` without `LOCK`. It loses counts in most runs, which shows
that the two masters do collide.

The programs and benches come from the audit in
[issue #623](https://github.com/hevangel/ai_hw_engineer/issues/623). Its oracle is the
text of Intel's and AMD's manuals. The programs were translated from NASM to GNU `as`.

## Not covered

- A locked read of a dirty line in the Cyrix 5x86. Its cache bench covers it.
- The AMD K5, which has its own cache and bus benches.
- 80286: the Accessed bit of a code segment. Only the formal check covers its lock.
