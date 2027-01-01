# Pentium II implementation plan

1. Establish an isolated packed integer execution unit. Check native
   MMX results before changing the Pentium Pro pipeline.
2. Standalone opcode and ModR/M decode, immediate shifts, moves, EMMS
   and physical x87 write intents are verified at the unit boundary.
3. The serialized build now connects both register and memory forms,
   immediate shifts, MOVD/Q and EMMS through the shared core. It checks
   faults, physical x87 state, FNSAVE/FRSTOR and branch recovery. Next
   compare the serialized baseline with renamed MMX dependencies, issue
   and bypass. Test cancellation with pending loads and repeated faults.
4. Audit C0 errata and SYSENTER behavior, implement SL264 identification and
   the MMX feature bit, enlarge both L1 caches and test the half-rate
   L2 and 233/66 clock
   relationship. Keep the Pro configuration under regression.
5. Verify package reset, coherency, ordering and software workloads,
   measure timing and publish synthesis limits before member sign-off.
