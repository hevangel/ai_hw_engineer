# AMD Athlon Model 1: implementation plan

New RTL with the prefix `k7_`. No core file of the K6 or K5 is used (spec section 11). Reused are test programs and
reference models, none of which came from RTL: Unicorn and QEMU, the host's x87 and MMX, the K6-2's 3DNow! model, the
PC board.

**State:** steps 1 to 7 and 8a done ([report](../report/final_report.md)). Step 8b is next.

| Step | Content | Done when |
| --- | --- | --- |
| 1 | Sources, specification, plans | Spec has a source or an assumption number for each rule |
| 2 | Package, MacroOp format, predecode, scan, alignment, direct-path decoders, entry points of the vector path | Every form in OPT app. F decodes to the printed path and pipe; three instructions per clock for all mixes of lengths |
| 3 | ICU, future file, integer schedulers, IEUs, AGUs, multiplier, against a simple memory | OPT tables 7 and 8 clock by clock; proofs of retirement and renaming; random integer programs match Unicorn |
| 4 | LS1, LS2, forwarding, D-cache with banks and MOESI, I-cache, both TLB levels, page walks with PAE | Forwarding rules as in OPT p. 86 to 90; random programs with paging and self-modifying code |
| 5 | MTRR, PAT, write combining, L2 tags and port | OPT tables 9, 10, 15 and 16 case by case |
| 6 | Bus: requests, probes, credits, ECC, start, disconnection | Proof of protocol rules; random probes against a model of a second processor |
| 7a | Vector path: sequencer, ROM, assembler; all integer instructions, real mode | Random programs match Unicorn; each fault leaves no trace |
| 7b | Protected mode, privilege, tasks, V86, SYSCALL, SYSENTER | K6's rules for these parts, on new microcode; random programs match QEMU |
| 7c | SMM, debugging, interrupts, INIT, CPUID, MSRs, MCA, counters, LOCK | ID table 19; events of OPT table 11 |
| 8a | FPU alone, with the real ICU: stack map, rename, scheduler, register file, FADD, FMUL with division and square root, FSTORE | Random x87 instructions match the host bit by bit; latencies of OPT table 22 |
| 8b | FPU in the core: x87 microcode with transcendental functions, BCD and environment, exceptions, FERR# and IGNNE# | Random programs match the host, bit by bit except A11; both BIOSes |
| 9 | MMX, 3DNow! and all 24 new instructions | Host for MMX extensions, model for 3DNow! |
| 10 | Branch prediction | Wrong predictions change timing only |
| 11 | Local APIC without pins, clock control, top `k7_argon.sv` | DS figures 4 and 5 on the pins |
| 12 | Doom and Quake through a model of the AMD-751; synthesis | Frames as in QEMU |

Each step also needs ten new seeds of 700 programs once programs can run (from step 3), planted faults, lint without
warnings, and synthesis of its modules.

## Decisions

- **Order.** The core comes before the bus, because the bus has the most assumptions (A1, A2). It sits behind an
  internal interface of line read, line write, state change and masked access, so that a correction stays in one module.
- **Line format.** Decode, ICU and retirement handle lines of three, empty places included, as in AMD's description. A
  MacroOp's place decides its pipe, so no arbitration between the integer schedulers is needed.
- **FPU as coprocessor.** It gets MacroOps from decode and permission from the ICU one clock later (OPT p. 223).
- **Models 2 and 4.** Model number, name string, L2 organization and APIC pins are parameters of a few modules.

## Risks

| Risk | Answer |
| --- | --- |
| Simulation speed: about three times the K6's state | Module benches first; core runs in parallel; two-state Verilator |
| Proofs of a 72-entry window do not finish | Prove with fewer lines, with the number of lines as parameter; full size in simulation |
| 21656 appears later and contradicts A4, A6 or A7 | These are confined to the MSR module and to microcode |
