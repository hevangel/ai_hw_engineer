# Card integration plan

Continue [#505](https://github.com/hevangel/ai_hw_engineer/issues/505)
and [#749](https://github.com/hevangel/ai_hw_engineer/pull/749) with the
shared FBI and TMU. Add a host transaction queue and configuration space,
serialize destination reads and writes with texture sampling, map linear
accesses and swaps, and implement digital scanout. Test reset, conflicts,
bank addressing, stalls, mixed rendering and CPU reads through the same
interface. Compare with original driver traces and game workloads as
they become available. Keep unsupported behavior explicit.
