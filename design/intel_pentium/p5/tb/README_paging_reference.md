# Reference archives with paging, privilege changes and exceptions

`tb/oracle.py` records Quake-era guests (CWSDPMI r1, DJGPP) that turn on
CR0.PG, run ring 3 code and take exceptions. This note fixes what the
archive files mean in that case, so the RTL bench (`tb/tb_replay.sv`) can
compare against them. With paging off nothing changes: a re-recorded Doom
2,000,000-retirement timer archive is byte-identical to one recorded by the
oracle before paging support (see `plans/quake_plan.md`).

## Addresses

| Field | Address space |
| --- | --- |
| `disk.trace` columns 1 and 3 (PC, next PC) | Linear: code-segment base + EIP. Equal to physical with paging off. |
| `disk.mem` transfer address | Physical address of the first byte. |
| `disk.exc` CR2 | Linear, as the guest sees it. |

Unicorn 2.1.4 memory hooks report the physical address of the first byte,
also with paging on (measured in `tb/test_oracle_paging.py`,
`PagedTraceTests`). The oracle keeps that address. The bench therefore
compares the RTL's physical bus address after its own translation, which is
also what a P5 drives on A31..A3.

A transfer that crosses a 4 KiB page boundary is one archive row. Its
address is the physical address of the first byte; the remaining bytes are
on the next linear page, whose frame can differ. The value is the whole
operand (for reads, the value Unicorn loaded, taken from its
`UC_HOOK_MEM_READ_AFTER` hook). The bench must split such a row by page
when the RTL issues two bus cycles.

When the second page of a crossing access is not present, Unicorn reports
the hook and then raises #PF without moving any byte. The oracle removes
that row, so a faulting instruction has no transfer for the access that
faulted. A non-crossing access to a not-present page reaches no hook.

## Page-walk reads and Accessed/Dirty writes

Unicorn walks the page tables with direct physical loads and stores and
reports no hook for them, so `disk.mem` contains no PDE/PTE reads and no
Accessed/Dirty updates. Measured Unicorn behaviour
(`UnicornBehaviourTests`): a TLB fill for a read or a code fetch sets
Accessed in the PDE and the PTE; a write also sets Dirty in the PTE; a
write through a 4 MiB page sets Accessed and Dirty in the PDE. Intel
241430-004 ch. 11 states that the processor sets these bits but not the
bus order of the updates.

Text for the RTL feature to copy into `spec/spec.md` and the RTL:

> ASSUMPTION: page-table reads and Accessed/Dirty updates are not part of
> the compared transfer stream. The P5 sets PDE.A and PTE.A when it loads
> a translation, and PTE.D (PDE.D for a 4 MiB page) on the first write
> through a translation whose D bit is clear, before the write itself
> (Intel 241430-004 ch. 11 states that the bits are set, not the order).
> The bench serves page-walk cycles from its own memory image, marks them
> so they are excluded from the `disk.mem` comparison, and checks the A
> and D results indirectly: any later guest read of a page-table entry is
> a normal transfer whose value the archive pins.

## Exceptions

Exceptions in protected mode reach `UC_HOOK_INTR` with the faulting EIP
for #DE (0), #NM (7), #GP (13) and #PF (14). CR2 is already set for #PF.
The error code is in the context blob at offset 5424
(`oracle.context_error_code`). An invalid opcode (#UD) is not a hook: it
ends `emu_start` with `UC_ERR_INSN_INVALID`, so the oracle stops there.
Each delivered exception appends `index vector error-code CR2` (hex) to
`disk.exc`. For #PF the oracle checks the error code's P and U/S bits
against its own page walk of CR2.

Interrupt and exception entry (`protected_interrupt_entry`) supports
16- and 32-bit interrupt and trap gates, same-level entry and entry to a
more privileged level through SS0:ESP0 (or SS1/SS2) of the current 16- or
32-bit TSS. Task gates, VM86 entry, and faults during entry itself stop
the oracle. Unicorn's own IRET returns to an outer level: it pops SS:ESP
and nulls DS, ES, FS and GS whose descriptor DPL is below the new CPL.

## Instruction bytes

Bytes the trace loop decodes before execution (prefixes, REP, flag-mask
lookups) are read by linear address. Bytes on a not-present page read as
zero; the guest takes #PF when it fetches them, and that row is then an
exception entry.
