# Intel 8080: aliases, XTHL order, HALT status found by external review (#289)

Escaped defects found by an external review (#289), not by the design suite
(issue #319 fixes them).

- Undocumented aliases faulted; the opcode sweep covered only 244 opcodes.
- XTHL wrote L before H; the suite compared against an oracle that writes low
  first, so the shared choice passed. Manual pp. 2-16..2-19 gives H to SP+1 first.
- HALT reported status 02 instead of 8Ah; injected XTHL and injected operand
  reads had wrong contracts.

Root cause: tests derived coverage and bus order from the same oracle and the
same reading as the RTL. Fix: 256-opcode sweep, oracle-blind `tb_bus_order`,
manual-cited ledger, negative control against the old RTL, CPUTEST regression.
Remaining gap: 8080EXM full run and physical-chip traces are open.
