# Protection cases

One set of small programs for protected mode, rings 0 to 3, virtual-8086 mode,
task switches and debug traps. Every program runs on each processor model of this
repository that has the feature. The expected results come from Intel's manuals,
and each case names its section.

```sh
bash design/i486_reference/scripts/run_privilege.sh            # all models
bash design/i486_reference/scripts/run_privilege.sh pipe p5    # some of them
bash design/i486_reference/scripts/run_privilege.sh -v ref     # list each case
```

| Name | Model |
| --- | --- |
| `i286` | `design/intel_80286` |
| `i386` | the shared 386 core in its 386 profile |
| `ref` | the same core in its 486 profile, `design/i486_reference` |
| `pipe` | `design/intel_80486dx` |
| `p5` | `design/intel_pentium/p5` |

The AMD K5 runs the same cases from its own script, `design/amd_k5/amd_k5/scripts/run_sim.sh`.
Three results in which AMD's manual or the K5 specification differs are in `DIFFERS` in `run_cases.py`.

`cases16.py`, `cases32.py` and `casesp5.py` come from the protection audit in
[issue #602](https://github.com/hevangel/ai_hw_engineer/issues/602).
`cases_debug.py` adds debug traps, x87 operands, branch limits, exception
delivery and less common 486 instructions. `base32.s` and `base16.s` hold the
descriptor tables, tasks and handlers. A handler records the first exception,
and the bench compares memory after the processor halts.

The run fails if a case does not match, or if a case listed as open does.

## Open cases

Intel's texts disagree on these. The models are unchanged until someone decides or
measures a real processor. They are in `OPEN` in `run_cases.py`.

1. **80286, a bad SS, DS or ES in a new task** (`task.ss-rpl-mismatch`,
   `task.ss-read-only`, `task.ds-dpl0-in-ring3-task`). The model raises #SS or #GP,
   as table 8-1 of the 286 manual says. Table 9-5 and `SWITCH_TASKS` in appendix B
   of the same manual say #TS.
2. **386 core, JMP to a task whose saved flags have NT set**
   (`task.jmp-clears-nt`). The core loads NT from the TSS, as the Pentium manual
   says (table 13-2). The 486 manual says that JMP clears it (table 7-2). The
   80486DX pipeline follows the 486 manual.
3. **LAR on an interrupt or trap gate**, found by reading. The 486 manual calls
   these types valid, and the Pentium manual does not. The 386 core and the
   Pentium reject them. The 80486DX pipeline accepts them.
