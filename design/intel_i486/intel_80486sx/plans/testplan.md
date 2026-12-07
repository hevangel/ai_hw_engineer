# Verification plan

Run the shared reset ROM on the named i486SX RTL top. Check the first fetch,
EDX and CR0, the read-only EFLAGS.ID bit, the invalid CPUID frame, BSWAP,
and the WAIT exception frame. With EM and TS clear, check the FNINIT and
status/control probe results in AX and RAM. With EM set, require #NM on
an x87 load before the operand reaches the external bus.

Boot the pinned Slackware Linux 1.2.13 kernel through the software FPU
detection path. Check paging, ring 3, timer and IDE interrupts, filesystem
I/O and copy-on-write in the shared Linux fixture. Keep native pin and
upgrade socket tests for the package implementation.
