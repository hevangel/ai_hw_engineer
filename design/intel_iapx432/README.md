# Intel iAPX 432 family

Canonical issue: [#479](https://github.com/hevangel/ai_hw_engineer/issues/479). One family folder and one public card; one native sub-issue per physical chip. Parent program: [ai_engineer#490](https://github.com/hevangel/ai_engineer/issues/490).

**Status: specifications written. The 43204 and 43205 exist in RTL with their pads and work together in simulation. The 43205 lacks three functions, and neither chip has an independent oracle. The 43201 and 43202 blocks run programs of several contexts and domains, with all integer and floating-point operators, fault handlers, tracing, and 37 of 45 object operators; the 43203 has no RTL.** This folder holds the source inventory, the revision decision and a written specification for each member, with checked tables. Nothing here claims a complete implementation.

| Chip | Function | Member issue | Folder |
| --- | --- | --- | --- |
| 43201 | GDP instruction decode unit | [#480](https://github.com/hevangel/ai_hw_engineer/issues/480) | [intel_43201](intel_43201/README.md) |
| 43202 | GDP execution unit | [#481](https://github.com/hevangel/ai_hw_engineer/issues/481) | [intel_43202](intel_43202/README.md) |
| 43203 | Interface Processor (I/O) | [#482](https://github.com/hevangel/ai_hw_engineer/issues/482) | [intel_43203](intel_43203/README.md) |
| 43204 | Bus Interface Unit (fault tolerant) | [#483](https://github.com/hevangel/ai_hw_engineer/issues/483) | [intel_43204](intel_43204/README.md) |
| 43205 | Memory Control Unit (fault tolerant) | [#484](https://github.com/hevangel/ai_hw_engineer/issues/484) | [intel_43205](intel_43205/README.md) |

**To continue this work, read the [handoff notes](HANDOFF.md).**

## History and importance

The iAPX 432 (developed as Project 8800) was Intel's 32-bit, object-based, capability-addressed "micromainframe", introduced in 1981 (the 43201/43202 and 43203 data sheets are both dated February 1981). It put protection, process dispatch, inter-process communication, dynamic storage allocation and fault-tolerant multiprocessing into hardware. It was commercially unsuccessful but is a landmark in capability and object architectures. The exact month of the first announcement is not established here; the earliest dated sources located are the February 1981 data sheets.

## Revision decision (source audit)

The GDP architecture changed across releases. Order 171860-004 (January 1984) states in its revision history: -001 Release 1.0 (01/81), -002 advance partial issue for Release 2.0 (10/81), -003 advance partial issue for Release 3.0 (10/82), -004 completed manual for **Release 3.2** GDP components, first released August 1983. Selected target: **Release 3.2**, pending a page-level audit. Earlier profiles (1.0, 2.0/2.1, 3.0) are retained as separate profiles where feasible; manual revisions are not to be mixed. Note that the Interface Processor manual on hand, 171863-003, covers Release 2.0 and 2.1 components, so the 43203 is pinned separately at Release 2.1. Its separate access and data segments do not match Release 3.2 objects, so it cannot share a memory image with the 3.2 GDP.

## Sources

Archive: <https://bitsavers.org/components/intel/iAPX_432/> (file names below are in that folder).

| Document | Use |
| --- | --- |
| 171860-004 GDP Architecture Reference Manual, Feb 1984 | Release 3.2 GDP architecture: primary |
| 171873-001 43201/43202 data sheet, Feb 1981 | Early GDP implementation, pins, bus |
| 171863-001 (Jul 1981), 171863-003 (Aug 1982) IP Architecture Reference | Interface Processor architecture |
| 171874-001 43203 data sheet, Feb 1981 | IP implementation, pins |
| 210963-001 43204/43205 data sheet, Mar 1983 (preliminary) | BIU/MCU, fault tolerance |
| 172487-001 Interconnect Architecture Reference Manual | Bus and interconnect protocol |
| US [4,473,880](https://patents.google.com/patent/US4473880A/en), [4,480,307](https://patents.google.com/patent/US4480307A/en), [4,438,494](https://patents.google.com/patent/US4438494A/en) | Intel interconnect patents: arbitration, RMW queue and bus grant rules missing from 172487-001. They describe an embodiment |
| 172098-001, 172172-001, System_432_670_Logic_Manual_Schematics | 432/600, 432/670 board-level profiles |
| 171821-001, 171858-001B, Organick 1983 | Background and tutorial; not normative |

Note: 210963-001 is marked Preliminary; the 43204/43205 contract is therefore provisional.

## Independent references

Search done 2026-12-22. No surviving Release 3.x software image or GDP
microcode was found, so no reference below is ground truth for Release 3.2.

| Reference | Release | What it offers | Limits |
| --- | --- | --- | --- |
| [AdaPX](https://github.com/syunnPC/adapx) (Apache-2.0) | 3.2 | Emulator of the GDP and parts of the IP | Written from the same manual, so it can share its errors. Built and run here: decoding, operand formats and data operators agree with our tables, except for five disputed opcodes ([comparison](intel_43201/spec/spec.md#62-comparison-with-the-running-emulator)). Object addressing agrees too, with [listed differences](intel_43202/report/final_report.md#comparison-with-adapx). 20 object operators, CALL and RETURN among them, agree with [listed differences](intel_43201/report/final_report.md#outside-evidence); the other 25 are not compared yet. No Period Count or service-period timeout found |
| [iapx432-image-builder](https://github.com/brouhaha/iapx432-image-builder) (GPL-3.0) | 1.0, partial 3.2 | Encoding and object definitions | Its author describes it as incomplete and untested |
| [iapx432-sbc](https://github.com/quasiengineer/iapx432-sbc) (no licence file) | 1.0 | Test board running programs on a real 43201/43202, with source programs and tick counts | Release inferred: the class codes match the image builder's 1.0 definitions, and 16 of 17 differ from Release 3.2. Its results do not transfer directly |
| [iapx432-gdp-uc-dis](https://github.com/brouhaha/iapx432-gdp-uc-dis) (GPL-3.0) | 1.0 | Microcode disassembler | No ROM contents included |
| Intel 432 floppy flux images ([July 2016 post](https://classiccmp.org/pipermail/cctalk/2016-July/025624.html)) | unknown | 8-inch Intel disks "containing software related to the 432". Possibly the only surviving Intel object code | Contents not inspected. The host named in the post returned 403 on 2026-12-22, and most disks were not yet decoded in 2016 |

## Plan and qualifications

Target architectural behavior first, not original microcode or exact cycles. Native timing, original microcode, electrical/pin compatibility and physical validation are separate milestones. An independent oracle (not derived from the RTL) and real historical 432 machine-code images are required before any member is signed off, per the repository's escaped-defect rules.

Progress: the Release 3.2 instruction encoding (46 class codes, format field, reference-field formats, 245 operator rows) is transcribed and mechanically checked in the [43201 specification](intel_43201/spec/spec.md). The manual contradicts itself on eight opcodes. Three are resolved by internal collisions. For the other five, the code space is gap-free only with the chapter 10 values, which are adopted pending confirmation on real object code (ledger A1).

The [43202 specification](intel_43202/spec/spec.md) now covers the object representation, the AD, EDV, object lock and object-table-entry layouts, all 16 system objects (113 AP slots and DP fields), object types and type rights, and the fault code formats with the type 0 list. It also covers the data-operator results and faults (276 rows checked against the page images and cross-checked against the opcode table), the SEND/RECEIVE common sub-operators and the chapter 8 floating-point rules (formats, operand validity, fault timing, and the signed-zero table, which matches IEEE 754 in all 110 cells). The fault levels and fault area layouts (chapter 12) are cross-checked against the chapter 9 object slots, and every object operator's fault list is cross-checked against the type 0 list, the object types and the opcode table. All 53 object-operator algorithms and the trace mechanism are documented, as is the behaviour outside single instructions from chapters 3 to 7 (address generation, caches, interprocessor messages, scheduling, dispatching modes and initialization). Its ledger (B1 to B54, C1 to C4, D1 to D4) records the manual's contradictions and open mappings.

The encoding tables agree with two third-party transcriptions apart from the five opcodes in ledger A1.

The [43203 specification](intel_43203/spec/spec.md) covers the Interface Processor at Release 2.1: windows, the 28 functions (29 table rows across the two modes), physical mode, messages, dispatching, initialization, faults, interrupts and pins. Its ledger (I1 to I20) records one gap that blocks message functions: the Release 2 port, carrier and communication segment layouts (I10). The descriptor layouts were recovered from the 1981 Workstation User's Guide (172097-001).

The [43204](intel_43204/spec/spec.md) and [43205](intel_43205/spec/spec.md) specifications cover the fault-tolerant interconnect: registers, memory bus messages, arbitration, error reporting, recovery, bus switching, shadowing, and the MCU's error correction and refresh. Their ledgers (J1 to J44, K1 to K58) list what the manual contradicts or omits, including the lock size and the check bit polarity.

Open next steps: locate real Release 3.2 code or hardware results for the open ledger items; find a Release 2 GDP manual (171860-002, not found online as of December 2026) for the 43203; find the interconnect Electrical Specification (172867, not found either) for the open 43204/43205 items; an independent oracle and the remaining proofs for the 43204 and 43205 (see their reports, [43204](intel_43204/report/final_report.md) and [43205](intel_43205/report/final_report.md)); a plan for the 43203. The processor is being built: the [joint plan](intel_43201/plans/implementation_plan.md) covers the 43201 and 43202 in 13 stages. Done are stage 0, the missing specification, stage 1, the instruction decoder and fetch unit, stage 2, the processor bus, which works with the 43204 in simulation, stage 3, the address unit with the object caches, and stage 4, the first processor that runs programs: sequencer, integer operators, branches and context, stage 5, floating point, stage 6, context-level fault handlers and tracing, and stage 7, the first object operators: access descriptors, CALL and RETURN. Stage 8, object creation, storage allocation, locks, indivisible operators, block move and interconnect moves, is done; stage 9, ports and processes, is next. The AdaPX emulator serves as a comparison model for each stage.
