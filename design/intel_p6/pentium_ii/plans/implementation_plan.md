# Pentium II implementation plan

1. Establish an isolated packed integer execution unit. Check native
   MMX results before changing the Pentium Pro pipeline.
2. Standalone opcode and ModR/M decode, immediate shifts, moves, EMMS
   and physical x87 write intents are verified at the unit boundary.
   Next connect length and prefix decode, address generation and the real
   register map. Test FSAVE/FRSTOR and pending faults across replay.
3. Integrate scheduling, bypass and precise retirement. Verify CR0.EM,
   TS, pending x87 exceptions and memory fault precedence. Enable the
   CPUID MMX feature only after programs run end to end.
4. Audit C0 errata and SYSENTER behavior, implement SL264 identification,
   enlarge both L1 caches and test the half-rate L2 and 233/66 clock
   relationship. Keep the Pro configuration under regression.
5. Verify package reset, coherency, ordering and software workloads,
   measure timing and publish synthesis limits before member sign-off.
