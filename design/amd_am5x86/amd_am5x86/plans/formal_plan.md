# Formal plan

`scripts/run_formal.sh` uses the Yosys SAT engine. The checks are bounded and
start from an arbitrary state followed by reset; they are not unbounded proofs.

| Block | Depth | Asserts | Covers |
| --- | ---: | --- | --- |
| Cache controller, array look-up abstracted | 8 core clocks | Requests and responses hold until accepted, a snoop excludes other array commands, a modified snoop hit gives HITM# and a write-back | Flush, HITM#, copy-back |
| Bus unit, `bus_en` free (any clock ratio) | 14 core clocks | No drive in HOLD or after BOFF#, address under AHOLD only for a write-back, no HLDA while a write-back is due, burst continuation | Data edges, write-back, HLDA, burst |

The assumptions on the bus unit are the hold rules that the controller asserts.
