# Implementation plan

1. Add a named transaction top using the shared i486 integer and
   write-through cache logic.
2. Apply the documented reset identification and numeric-unit
   configuration.
3. Run the shared variant diagnostic ROM and the existing i486DX and
   i386 regressions. Then qualify the member on a historical workload.
4. Qualify the native pin behavior and remaining hardware limits.
