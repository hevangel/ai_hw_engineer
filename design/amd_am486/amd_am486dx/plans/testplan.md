# Verification plan

Run the shared reset ROM on the named Am486DX RTL top. Check the first
fetch, the Bx signature in EDX, the fixed CR0.ET bit, the read-only
EFLAGS.ID bit, BSWAP and the CPUID and WAIT exception frames. Require the
integrated x87 to store single-precision 1.0 with no external coprocessor
cycle or unexpected exception.

Boot the pinned Slackware Linux 1.2.13 kernel with the integrated x87
enabled. Check paging, ring 3, timer and IDE interrupts, filesystem I/O
and copy-on-write in the shared Linux fixture.

At the native package pins, scan the reset-selected Bx IDCODE and the
four-bit instruction capture field. Check the serial BYPASS delay,
SAMPLE/PRELOAD, EXTEST drive and output enables, pause/resume, TDO
enables, and TAP persistence across processor RESET. Boot from the hardware
reset vector over the package bus and check the Halt cycle. Electrical
timing and the built-in self-test algorithm require separate checks.
