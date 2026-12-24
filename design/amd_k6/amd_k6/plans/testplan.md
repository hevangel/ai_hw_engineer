# AMD-K6 test plan

| Check | Oracle |
| --- | --- |
| Length of each opcode in all size combinations | Capstone |
| Meaning of the decoded operations | An interpreter of the operations against Unicorn |
| Decode type and operations of each opcode | DS tables 10 to 12, read from the document by `tb/read_tables.py` (805 rows; two IMUL rows by hand), with corrections C4 and C5 |
| Clocks of short sequences | The sample tables of OPT ch. 3, clock by clock, with C11 |
| Issue, renaming, retirement | [Proofs](formal_plan.md) |
| Microcode operations: scratch registers, wrong branches, special registers | Random groups against the interpreter |
| Shifts through carry, double shifts, multiply, divide, decimal, conditional moves in unit X | Unicorn running the x86 instruction |
| Integer programs, every retired instruction | Unicorn |
| x87, 30% of the instructions with random exception masks | The host processor |
| MMX, all instructions and mixed with x87 | The host processor |
| Paging, mode changes, x87 errors | The K5 specification's list of inherited rules, each with its test |
| Protection | `design/i486_reference/tb/privilege` |
| Bus states, order of misaligned and burst cycles | DS figure 44, tables 20 to 22 |
| Real software | Doom and Quake against QEMU |

Rules taken from the K5's escaped defects:

- A test that fixes a control register says so in the report.
- A lookup that is made in two places has one test for each.
- A group of operations that retires together is tested with an exception in each position.
- No sequence starts that cannot be interrupted before all its fault checks are done.
