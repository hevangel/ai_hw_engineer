# 2026-12-23 - Protection: rings, task switches and virtual-8086 mode

**Design:** `design/intel_80486dx`, `design/intel_80386/intel_80386dx` (the core of all 386 and 486 class chips here except the pipeline), `design/intel_pentium/p5`.
**Found by:** an external audit with about 290 small programs, [hevangel/ai_hw_engineer#602](https://github.com/hevangel/ai_hw_engineer/issues/602). Its oracle is the text of Intel's manuals.

## What broke

| Design | Defect |
| --- | --- |
| 80486DX pipeline | A ring-3 program could become ring 0: `LIDT`, `CLI`, `POPF` and the other privileged instructions ran at any level. Segment limits and access rights were never checked. Far calls could write supervisor pages. Ring-0 data segments stayed usable after a return to ring 3. INT n in a V86 task bypassed the monitor. Most faults, and some valid instructions, stopped the CPU. |
| 386 core | After a segment fault in a task switch, the first segment load of the handler restarted the handler. A switch to a V86 task kept the old LDT. A task switch kept the local breakpoint enables. IRETD to V86 cut an EIP above FFFFh. |
| Pentium P5 | Far transfers used the ring-3 stack with supervisor rights. A task switch ignored the granularity of the LDT and did not load VIF and VIP. Code could run past offset FFFFh. |

## Why verification missed it

- **Correct software does not test protection.** The pipeline booted Linux and Windows and ran Doom and Quake. None of them tries a forbidden access at boot and checks that it fails.
- **A limit in the report was not treated as a defect.** The report said "full segmentation checks remain open". Nobody had written down that ring 3 was therefore not a ring.
- **The 386 core was compared with Bochs only on the paths of real programs.** None of them had a bad segment in a new task whose handler then loads a segment.
- **The Pentium's oracle shared the defect.** The RTL followed QEMU's helpers for the stack rights of far transfers, and the comparison ran against Unicorn, which is built on QEMU. Only the manual could show the difference.

Writing more cases then found two defects that the audit had not: the 486 profile of the 386 core did not check the alignment of x87 operands, and a new check in the pipeline stopped the CPU on a numeric store to a read-only segment.

## Fix and re-verification

- The pipeline keeps the full hidden state of each segment, checks every access before the bus cycle, and sends all faults through one delivery path with #DF and shutdown. Task gates, CALL and IRET task switches, debug traps and alignment checks are new. It went from 68 to 174 matches of 174, and Linux 1.2.13 still boots.
- The 386 core and Pentium defects are fixed at their source. The physical-capture replay, the review benches, the Pentium core suite and the Linux boots pass again.
- Results are in the reports of the designs.

## Prevention

- `design/i486_reference/scripts/run_privilege.sh` runs the audit's cases and 30 new ones on five models. It is part of `run_all.sh` of the 80286, 80386, 486 reference, 80486DX and Pentium designs. It fails if a case changes in either direction.
- **Rule:** a processor that implements a protection mechanism needs tests that violate it. Booting an operating system is not evidence for protection.
- **Rule:** a model that copies a choice from an emulator cannot use that emulator to verify it. Cite the manual for it.
- **Rule:** a missing check is listed as a defect with its effect ("ring 3 can write any page"), not as "remaining work".

## Left open

Three points on which Intel's manuals disagree. The models are unchanged. See [the case README](../design/i486_reference/tb/privilege/README.md#open-cases).
