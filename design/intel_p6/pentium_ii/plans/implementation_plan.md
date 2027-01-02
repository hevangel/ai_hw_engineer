# Pentium II implementation plan

1. Establish an isolated packed integer execution unit. Check native
   MMX results before changing the Pentium Pro pipeline.
2. Standalone opcode and ModR/M decode, immediate shifts, moves, EMMS
   and physical x87 write intents are verified at the unit boundary.
3. Register MMX now uses the shared rename, issue, bypass and
   retirement paths. Compare against the serial baseline in the report.
   Memory forms use the load and store queues with a waiting micro-op
   ahead of the address. Split MOVQ tests now cover remapping and cache
   policy changes in the page-fault handler and interrupts on retry.
   Next measure forwarding and replay under queue pressure. Changes
   by another agent during an active transfer remain unverified.
   Check multiply latency and pairing restrictions against C0 evidence.
4. The SL264 build now selects the C0 signature, MMX feature bit,
   16 KiB L1 caches and 512 KiB L2. The package models half-rate L2 and
   the 233/66 clock relationship. The single-line and split lock tests
   include dirty interventions, retry, deferral and mixed memory types.
   Extend coverage to multiple outstanding deferred transactions. Audit
   C0 errata and debug traps across SYSENTER/SYSEXIT. Keep the Pro
   configuration under regression.
5. Verify package reset, coherency, ordering and software workloads,
   measure timing and publish synthesis limits before member sign-off.
