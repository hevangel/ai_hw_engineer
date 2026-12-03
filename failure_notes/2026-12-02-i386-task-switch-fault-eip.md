# 2026-12-02 — 386: fault after the task-switch commit point reported the old EIP

**Design:** `design/intel_80386/intel_80386dx/src/intel_80386_core_pm.svh` (task switch, `S_TASK`).
**Found by:** PMCOV.COM (coverage-guided directed test), section J. It JMPs to
a 386 TSS whose DS selector is past the GDT limit. The lockstep against Bochs
showed a different EIP in the #TS exception frame.

## What broke

A fault raised while loading the new task's segment registers is taken in
the new task (Intel 386 PRM, section 7.6). The pushed CS:EIP must point to the
first instruction of the new task, loaded from its TSS. The RTL loaded the
new EIP into a holding register (`n_eip`) and wrote it to EIP only when the
switch completed. A fault during the segment loads therefore pushed the
EIP of the JMP that started the switch, while the rest of the state (CS,
EFLAGS, the general registers) already belonged to the new task.

## Why verification missed it

No traced program, directed test or capture raised a fault after the commit
point of a task switch. The 2026-12-02 coverage run listed the
`Faults from step 30 on are taken in the new task` region as unreached, which
is why PMCOV targets it.

## Fix and re-verification

- At the commit step (tstep 30), EIP is loaded from `n_eip`, so a later fault
  reports the new task's first instruction.
- Re-verification: the cov scenario (PMCOV, FPUCOV) in lockstep on the core,
  DX and SX models, and the full software regression.

## Prevention

- Code coverage is now measured (`scripts/run_coverage.sh`); every
  uncovered sequencer region gets a directed test or a waiver entry.
