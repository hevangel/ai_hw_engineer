# Formal plan

Bounded model checking with the Yosys SAT engine. These are not unbounded proofs.

| Harness | Property | Depth |
| --- | --- | --- |
| `formal/prefetch_props.sv` | Every queued byte matches memory at the address decode expects, across consumption, redirects, predictions and loop reuse. Uses an 8-byte line, 16-byte store, and jumps within one 64-byte window | 6 |
| `formal/write_buffer_props.sv` | With load bypass, a byte, word or doubleword load returns the newest stored value | 10 |

Each harness was checked against a planted bug: removing the capacity check in
the buffer, and removing the overlap check in the write buffer. Both fail.

The cache, the branch predictor and the pipeline have no formal proof; they rely
on simulation.
