# Verification plan

Run the shared reset ROM on the named Am486DX RTL top. Check the first
fetch, the Bx signature in EDX, the fixed CR0.ET bit, the read-only
EFLAGS.ID bit, BSWAP and the CPUID and WAIT exception frames. Require the
integrated x87 to store single-precision 1.0 with no external coprocessor
cycle or unexpected exception.

Boot the pinned Slackware Linux 1.2.13 kernel with the integrated x87
enabled. Check paging, ring 3, timer and IDE interrupts, filesystem I/O
and copy-on-write in the shared Linux fixture. Keep timing, boundary
scan and electrical checks for the package implementation.
