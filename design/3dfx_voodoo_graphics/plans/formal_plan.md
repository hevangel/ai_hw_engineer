# Card formal verification

Use SBY and Z3 to prove queue occupancy, pointer relationships, head
stability and first-word forwarding. Cover simultaneous transfers and
backpressure. For the EDO bank, prove strobe exclusion, phase ordering,
row setup, column and data stability and display queue bounds. Cover
host reads, host writes, display completions and overflow. Only assume
initial reset. These are safety checks. The dynamic tests exercise
service under load. No analog, timing or arbitrary liveness proof is
implied. See also the [FBI](../fbi/plans/formal_plan.md) and
[TMU](../tmu/plans/formal_plan.md) plans.
