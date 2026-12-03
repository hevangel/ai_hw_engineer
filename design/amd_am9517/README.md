# AMD Am9517 / Am9517A multimode DMA controller

Four independent channels transfer data between memory and peripherals, with
fixed/rotating arbitration, several service modes, automatic reload, memory
copy/fill and cascade expansion. It lets an eight-bit CPU delegate bulk transfers
and provides the foundation for the familiar compatible DMA programming model.

`src/amd_am9517.sv` implements both revisions with explicit selection:
`parameter bit REV_A = 1'b0` (default, original Am9517) and `REV_A=1` (Am9517A).

**Am9517** first documented: **by 1978**, public manufacturer announcement. AMD calls
the Am9517 new in its advertisement in the January 19, 1978 issue of
[Electronics](https://www.worldradiohistory.com/Archive-Electronics/70s/78/Electronics-1978-01-19.pdf),
PDF77–78. This is announcement evidence, not an asserted exact first-shipment
date; an earlier introduction has not been established.

**Am9517A** source evidence: 1980 AMD MOS LSI Data Book (bitsavers trailing-edge),
Am9517A Multimode DMA Controller section. The A-revision is qualified
independently with separate tests/results; original Am9517 regressions remain
the evidence for `REV_A=0`.

**Verified functional reconstruction (Am9517 `REV_A=0` and Am9517A `REV_A=1`).**
The complete lint, formal (BMC, unbounded PDR, cover for both `REV_A=0` and
`REV_A=1`), native simulation (shared `tb_top` for both revisions plus directed
`tb_top_a` for `REV_A=1`), UVM, original-firmware, actual cascade, code coverage
and Yosys synthesis (both revisions) flow passes. Original AMD semantics were
audited against manufacturer documentation before adapting the project-owned
Intel 8237A starting point. The independent module implements the documented
AMD and Am9517A differences (including DS80 7-138 demand+autoinitialize
active-going DREQ edge restart under `REV_A=1` and trailing-edge CPU strobe
commits) and retains explicit timing/silicon assumptions (A1–A8).

- [Specification and assumptions](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Validation report](report/final_report.md)
- [Coverage report](report/coverage_report.md)
- [Source and reuse assessment](references/README.md)
- [Original STUP/SDMA firmware](references/original_firmware.md)
- [AMD primary-source manifest](../../references/amd/README.md)

Primary source: [1979 AMD Designer's Guide](https://bitsavers.trailing-edge.com/components/amd/_dataBooks/1979_AMD_The_Designers_Guide.pdf),
PDF245–260 and297–316. Original AMD software appears on PDF311–314.

Run `sh design/amd_am9517/scripts/run_all.sh` inside `ai-hw-engineer:latest`.
The flow includes formal, Verilator/xezim simulation, UVM, original manufacturer
software on Am9080A, an actual two-controller cascade, code coverage and Yosys
synthesis. The CPU fixture uses the existing pinned external 8080 ISS.
