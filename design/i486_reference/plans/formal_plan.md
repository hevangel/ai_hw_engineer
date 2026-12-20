# Formal plan

Use Yosys SAT on set zero as a representative set. The proof fixes the
set index and leaves tags, data, way selection and commands unconstrained.
Prove uniqueness of valid tags, at most one matching way, miss data and
reset/flush invalidation. Find a reachable hit after reset and fill so the
proof exercises a cache that can become valid.

Use the directed testbench to check address decoding and isolation across
all 128 sets, plus masked stores and command priority.

For the controller, abstract the cache lookup outputs and check eight
steps of ready/valid transport, response stability, transfer stability
and fill completion. Find a reachable fill with the same abstraction.
The directed controller test drives the actual array and replacement tree.

For the native 32-bit sequencer, check eight steps of bus output gating,
ownership and continuation after RDY# or BRDY#. Cover a completed transfer.
