# Verification report: AMD-K6

Interim report of 24 December 2026, for step 1 of the
[plan](../plans/implementation_plan.md): predecoder and instruction decoder.
Command: `scripts/run_all.sh`.

| Check | Result |
| --- | --- |
| Lint | PASS |
| Decode type, operations and length of the data sheet's 802 opcode rows, 24,020 encodings | PASS, with the corrections C4, C5 and C7 to C10 of the specification |
| Length of all opcodes in 16- and 32-bit code with size prefixes, against Capstone | PASS, 31,162 instructions |
| Random programs: the decoded operations, run by an interpreter, against Unicorn (registers, flags, stores, branch target) | PASS, 3,000 programs, 53,397 instructions in 48,280 clocks with 5,117 pairs; also with seeds 2 and 3 |
| Pairing, prefix, line-end, LOCK and exception cases | PASS, 70 cases |
| Values passed to the microcode | PASS, 16 cases |
| Yosys synthesis, no latches | PASS |

Twelve faults were put into the RTL on purpose. The first version of the tests
found eight; tests were added until they found all twelve.

## Limits

- Nothing runs on this decoder yet: no scheduler, units, caches or microcode.
- For x87 and MMX instructions only type and number of operations are checked,
  not the register numbers and codes inside them.
- Clocks are checked only as far as the pairing rules go.
- Pairing of a branch with a wrong prediction, and code segment limits, belong
  to the fetch unit of a later step.
