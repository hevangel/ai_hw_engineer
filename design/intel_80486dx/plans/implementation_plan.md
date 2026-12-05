# Implementation plan

1. Build and verify the physically addressed cache array against Intel 240440-002 §§5.1–5.3.
2. Add the cache controller for replacement, cacheability, line fills, write-through, write buffering and snoop ordering. Use Intel's native bus timing diagrams for the external interface.
3. Audit the existing [80386 execution core](../../intel_80386/) for portable logic. Implement the 486-specific instruction, exception, paging, reset and x87 contracts against the 486 manuals.
4. Qualify the integrated processor with independent traces, exact instruction addresses, historical BIOS and DOS runs, and a separate native bus and hardware acceptance pass.
