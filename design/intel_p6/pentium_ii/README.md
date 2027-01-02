# Intel Pentium II

Intel's [April 1997 datasheet](https://datasheets.chipdb.org/Intel/x86/Pentium%20II/24333501.PDF)
describes the first 233, 266 and 300 MHz desktop parts. Introduced in
1997, the Pentium II combined the out-of-order P6 core with MMX and
moved the L2 to a dedicated half-speed bus inside a Slot 1 cartridge.
The datasheet date identifies the document revision. We leave the exact
launch day unspecified.

[Member #423](https://github.com/hevangel/ai_hw_engineer/issues/423)
targets SL264, stepping C0. The [packed ALU](src/p2_mmx_alu.sv)
now executes programs through the shared P6 fetch, decode and retirement
path. Register forms use the x87 map, register alias table, reservation
station and both ALU ports. Memory forms use the P6 load and store
queues. The [protected-mode tests](../pentium_pro/tb/test_protection.py)
restart split MOVQ after a page fault, remap both pages and inject
NMI or INTR between uncached grants.
The [standalone decoder](src/p2_mmx_exec.sv) provides the
reference for checking access width and register selection.
The default Pentium Pro build excludes this path. The SL264 build
reports signature 0633h and MMX, with 16 KiB instruction and data caches
and 512 KiB unified L2. The package advances L2 every other core clock.
Sample bus handshakes on `bus_tick`, which alternates three and four
core clocks between transfers when ready. The core-only fixtures keep
full-rate memory. SYSENTER and SYSEXIT use the legacy 32-bit privilege
transition path. CPUID reports SEP and MMX. Multiply latency remains an estimate.

Run `bash scripts/run_reset.sh` for bootstrap and secondary processor
startup and `bash scripts/run_cache.sh` for both data-cache configurations
and the SL264 instruction-cache capacity test.
Run `bash scripts/run_core.sh` for integrated instruction tests or
`bash scripts/run_all.sh` for the unit, formal, synthesis, core, protection
and FreeDOS suites. Use x86-64 Linux with MMX, GCC, GNU binutils, Python,
Unicorn 2.1.4, keystone-engine 0.9.2, Verilator and Yosys with slang.
Set `YOSYS=yowasp-yosys` for YoWASP. FreeDOS uses the Pro runner's
digest-checked archive download. Set `FREEDOS_ZIP` to an absolute local
archive path for offline regression. Core artifacts go under
`../pentium_pro/work/` and share the protection and FreeDOS fixture paths.

- [Member specification and Intel sources](spec/spec.md)
- [Implementation sequence](plans/implementation_plan.md)
- [Native test plan](plans/testplan.md) and [formal scope](plans/formal_plan.md)
- [Measurements and limitations](report/final_report.md)
