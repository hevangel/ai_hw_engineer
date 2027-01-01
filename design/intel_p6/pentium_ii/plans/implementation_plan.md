# Pentium II implementation plan

1. Establish an isolated packed integer execution unit. Check native
   MMX results before changing the Pentium Pro pipeline.
2. Define decode, immediate shift expansion, MOVD/MOVQ and EMMS.
   Alias the eight physical x87 registers. Test TOP, tags, exponent
   fields, save/restore and pending exceptions through faults and replay.
3. Integrate scheduling, bypass and precise retirement. Verify CR0.EM,
   TS, pending x87 exceptions and memory fault precedence. Enable the
   CPUID MMX feature only after programs run end to end.
4. Audit C0 errata and SYSENTER behavior, implement SL264 identification,
   enlarge both L1 caches and test the half-rate L2 and 233/66 clock
   relationship. Keep the Pro configuration under regression.
5. Verify package reset, coherency, ordering and software workloads,
   measure timing and publish synthesis limits before member sign-off.
