# Intel 8080 implementation plan

1. Establish Intel's documented architecture and functional bus boundary
   before RTL. Resolve ANA/ANI from Intel's later 8080/8085 manual; record
   ambiguous interrupt details and excluded silicon behaviors explicitly.
2. Adapt the verified Am9080 controller into independent Intel modules. Keep
   the AMD design unchanged; this first implementation favors a reviewable
   adaptation over a shared-core refactor affecting both processors.
3. Implement Intel ANA/ANI AC in the ALU. Use the existing pinned, unmodified
   external Intel emulator directly, without the AMD adapter. Share the
   vendored oracle by repository-relative path rather than duplicate it.
4. Adapt exhaustive ALU tests, all 244 documented opcode tests, exact PC and
   actual next-executed-instruction checks, UVM and formal proof/cover.
   Add explicit ANA/ANI operand-bit-3 cases to catch the AMD/8085 differences.
5. Run original TST8080.COM and 8080PRE.COM through the functional bus and
   compare every retirement and memory/I/O effect against independent traces.
   Verify hashes; never patch diagnostic instruction bytes.
6. Complete lint, formal, ALU/opcode/software simulation, UVM and synthesis.
   Record actual results and remaining limitations before submitting a PR.
7. Issue #319 milestones (done): undocumented aliases executed through
   `canonical_opcode()`, XTHL order and HALT 8Ah fixed per the manual,
   injected-XTHL fault removed, directed bus-order tests with a negative
   control on the old RTL (`b508385`); CPUTEST regression and 8080EXM long
   target; native top `intel_8080_native` (core unchanged, stepped once per
   bus transfer) with a generated 256-row T-state table, native formal and
   mutation controls. Still open: physical-chip traces, 8080EXM full run,
   CP/M and 8K BASIC system boots, Space Invaders native variant, Intel
   historical evidence for multi-byte interrupt operand timing. Computer/board/system builds are
   outside scope; historical software is used only as a chip test stimulus.

Module hierarchy: `intel_8080_native` instantiates `intel_8080`, which instantiates `intel_8080_alu`. Runtime RTL has
no dependency on the AMD design; only verification shares its immutable
third-party C oracle. Test/build outputs belong in ignored `work/`.
