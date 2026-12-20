# Specification: Intel 80386SX profile

## 1. Overview

The 386SX is the 386 architecture behind a 16-bit external data bus and a 24-bit physical address. Architectural behaviour (instruction set, modes, faults, paging) is exactly the shared core's, specified in the [386DX specification](../../intel_80386dx/spec/spec.md). This document covers only what differs.

## 2. Differences from the DX

| Item | 386DX | 386SX |
| --- | --- | --- |
| Data bus | D31–D0, BE3#–BE0# | D15–D0, BHE#/BLE# |
| Address | A31–A2 (4 GB) | A23–A1 (16 MB) |
| Dynamic bus sizing | BS16# selects 16-bit cycles | always 16-bit; no BS16# |
| Physical address | 32 bits | 24 bits (wraps at 16 MB) |
| Coprocessor | 80387 | 80387SX |

## 3. Bus unit (`intel_80386sx_bus`)

- **State timing.** One `clk` is one bus state; the CLK2 phase is not modelled. A cycle is T1 (ADS# low, address and cycle definition valid) followed by T2 states until READY# is sampled low at the end of a T2.
- **Splitting.** A core transaction of 1–4 bytes becomes one to three word cycles in ascending address order. Each byte uses the lane of its address: BLE# selects D7–D0 for even addresses and BHE# selects D15–D8 for odd ones. A dword at an odd address is a BHE#-only cycle, a word cycle, then a BLE#-only cycle.
- **Cycle definition.** M/IO#, D/C# and W/R# as on the DX. INTA is two locked cycles at byte addresses 4 and 0, with the vector on D7–D0 of the second. Halt is a write cycle at byte address 2; shutdown is a write cycle at byte address 0.
- **Address width.** The SX drives A23–A1, so physical addresses wrap at 16 MB. The trace bench maps the BIOS ROM at FF0000h–FFFFFFh and runs Bochs with 15 MB of RAM.

| Id | Assumption | Status |
| --- | --- | --- |
| B1 | NA# pipelining is built within a transaction and across transactions for the prefetch queue's next code read; core data transactions start with a T1 | Exercised by the SX pin-level lockstep runs (NA# asserted randomly in T2) |
| B2 | No idle states between the INTA cycles; the prefetch-driven bus order of the part is not modelled | Needs the datasheet timing diagrams and a physical trace |
| B3 | The split order of misaligned transfers (ascending address) | Unvalidated against a physical SX |

## 4. Status

Built and verified functionally at the pins (see the DX report, software gate). Bus timing has not been compared with a physical SX or board trace. The 386EX captures used for the core are not SX bus evidence.
