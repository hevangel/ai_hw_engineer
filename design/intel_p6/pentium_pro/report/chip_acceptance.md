# Pentium Pro chip model acceptance

[Issue #422](https://github.com/hevangel/ai_hw_engineer/issues/422)
covers a synthesizable model of one physical processor family member.
The deliverable ends at the transaction ports of `p6_chip`. The package
contains a processor and a full-speed unified L2. All logic uses a single
core clock. The test BIOS, external bus agent and software are fixtures.

## Evidence by criterion

| Issue criterion | Evidence | What it establishes |
| --- | --- | --- |
| Primary sources and assumptions | [Specification](../spec/spec.md), especially the chip boundary, twelve stages and assumption ledger | Intel V1 package, voltage and bus descriptions, V2 instructions and identification, V3 system behavior. Model assumptions are separate from published facts. |
| Synthesizable implementation | [Package](../src/p6_chip.sv), [core](../src/p6_core.sv), [L2](../src/p6_l2.sv), [bus](../src/p6_bus.sv) | Configurable 256 and 512 KiB L2, 36-bit physical addresses and 64-bit data transfers. The core uses a three-wide front end, 40-entry reorder buffer and 20-entry reservation station. |
| Independent oracles | [Test plan](../plans/testplan.md), [lockstep bench](../tb/lockstep.cpp), [host arithmetic vectors](../tb/fp_vectors.c) | Unicorn checks architectural execution, including next instruction and memory. Host x86 supplies arithmetic vectors. Manufacturer examples and self-checking programs cover model-specific results such as CPUID. |
| Repeatable verification | [Report](final_report.md), [formal plan](../plans/formal_plan.md), [commands](../plans/handoff.md#tools) | Simulation covers units, integrated software and external transactions. Proofs have individual scopes. Synthesis checks units and hierarchical wrappers. |
| Limits | Sections below and [open points](../plans/handoff.md#remaining-work) | Identifies what still needs implementation or a hardware reference. |

## Reproduction

From this member directory, use Verilator, Yosys with slang, GNU binutils,
a compiler with 32-bit x86 support, Python, Unicorn and Keystone. Start
with the focused identification and startup checks.

```sh
bash scripts/run_lint.sh
bash scripts/prove_cpuid.sh
bash scripts/run_reset.sh --matrix
bash scripts/run_freedos.sh --package
```

The full entry point is `bash scripts/run_all.sh`. It runs the historical
software fixtures and validates the FreeDOS archive digest. Supply
`FREEDOS_ZIP` as an absolute path to run offline. The optional
`scripts/compare.sh` also requires the repository's K5 and P5 simulators.
The comparison script checks K5 and P6 retirement addresses and records
the Pentium's separate timing window. The clock ratios describe the
models on these workloads.

## Limits of the evidence

- The package implements digital transfers and arbitration. Electrical
  levels, PLL behavior, pin phases, physical bus clock ratios and AC
  timing are outside the measured results. The watchdog uses the
  default part's ratio even on the larger cache.
- System management mode, external bus reinitialization, generation of
  ECC and parity events, some monitoring events and sequencer watchpoints
  remain unimplemented. Machine-check injection tests the handling of
  supplied events. It does not validate a physical error detector.
- Original silicon has not validated all x87 exception combinations,
  cycle counts, undocumented encodings, selector edge cases or errata.
  Host x87 and Unicorn have different coverage. A passing boot tests a
  path through the processor, without verifying every instruction.
- L2 admission and bus arbitration bounds require eligible turns.
  No end-to-end proof guarantees retirement under arbitrary external
  behavior. The coupled engine proof uses reduced arrays. Generic unit
  synthesis and black-box wrapper checks do not establish placed design
  frequency, power or timing closure.
- The report identifies slower workloads and benchmark windows. There
  is no general performance or silicon-equivalence claim.
