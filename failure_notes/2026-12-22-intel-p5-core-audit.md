# Intel P5 core: architectural defects found by a source audit — 2026-12-22

## What broke and how it was found

`p5_core` passed 22 randomized fixture seeds, 24,000 FPU vectors and
replays of the PC DOS, Doom and early Quake boots. A line-by-line read of the
RTL against Intel 241430-004, before running any simulation, then found
defects in these groups:

| Group | Defects |
| --- | --- |
| Fetch | a prefetch page fault could be delivered for code never executed; a fetch past the CS limit gave #PF instead of #GP |
| Encodings | undefined opcodes, bad LOCK forms, LAR/LSL/LTR and similar in real mode, bad control-register numbers stopped the core or executed instead of raising #UD |
| Interrupts | no one-instruction shadow after STI, MOV SS and POP SS; REP strings held off INTR to the end; the real-mode table ignored IDTR; EXT was missing from error codes; gate targets were not checked against the CS limit |
| Task switch | 16-bit TSS selectors read at the wrong step; the old state saved in the new TSS's format; wrong vector for an absent SS; a fault in a late step restored the outgoing task |
| Data | BT/BTS/BTR/BTC memory bit offsets treated as unsigned; DAS and AAA/AAS borrow and carry; POP SS used the new stack size; INS read its port before a destination fault was known |
| Control | near branch past the CS limit faulted at the target, not at the branch; reserved CR0/CR4 combinations accepted; CPUID above leaf 1 returned zeros |
| Bus | the write-back of a snooped line shared the data cache's request path, so AHOLD with a waiting miss or replacement would deadlock; HOLD waited until no request was pending; an inquiry in the last clock of a line fill was lost |

The bus defects were found later the same day, while reading `p5_dcache` and
`p5_biu` against 241428-003 sec. 6.3.3.4 and 6.4. No bench drove EADS#, AHOLD or HOLD.

## Root cause and why verification missed it

- **The fixtures and the RTL had the same scope.** `test_core32.py` never
  emitted a BT-family memory form with a register offset, or a
  decimal-adjust instruction. No seed count could reveal those defects.
- **The oracle is wrong or silent in the same places.** QEMU 5.0 behind
  Unicorn does not check some conditions Intel lists. Our own `oracle.py`
  also fixed the real-mode vector table at address 0, exactly like the RTL.
- **Replay compares only what software does.** DOS, Doom and Quake do not
  execute undefined opcodes, move the real-mode IDT or fault mid-switch.
- The replay archive gives INTR rows only where QEMU would accept them, so a
  missing interrupt shadow is invisible to it.

## Fix and re-verification

- `src/p5_core.sv` and `src/p5_fetch.sv` corrected; citations are in the RTL.
- New directed program `tb/test_core_arch.py` with `tb/tb_arch.sv`: 73 checks
  whose expected values come from Intel 241430-004, not from an emulator.
- `tb/p5_snooper.svh` plays a second bus master in the randomized fixtures and
  the directed programs. Undoing the write-back or the fill fix makes it
  fail. It does not detect the old HOLD priority: no fixture keeps requests
  waiting long enough.
- `tb/test_core32.py` now generates BT-family memory forms with signed
  offsets and the decimal-adjust instructions.
- Run on the RTL from before the audit, the directed program hangs and
  core32 seeds 1 to 3 fail, so the new tests detect the old defects.
- After the fix, all of `run_core.sh`, the scalar suite without a disk, the
  protected-mode directed benches, the unit tests and formal pass.

## Prevention

- `run_core.sh` runs the directed architecture program on every invocation.
- A condition for which the reference model is known to be wrong or silent
  belongs in `test_core_arch.py` with a manual citation, not in a mask.
- When adding an instruction to the RTL, add its operand forms to a
  generator in the same change. An unsupported form in the generator's own
  list is a coverage gap, not a passing test.
