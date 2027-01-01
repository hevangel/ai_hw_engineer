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
4. The SL264 build now selects the C0 signature, MMX feature bit,
   16 KiB L1 caches and 512 KiB L2. The package models half-rate L2 and
   the 233/66 clock relationship. The single-line and split lock tests
   include dirty interventions, retry, deferral and mixed memory types.
   Extend coverage to multiple outstanding deferred transactions. Audit
   C0 errata and SYSENTER/SYSEXIT before advertising SEP. Keep the Pro
   configuration under regression.
5. Verify package reset, coherency, ordering and software workloads,
   measure timing and publish synthesis limits before member sign-off.
