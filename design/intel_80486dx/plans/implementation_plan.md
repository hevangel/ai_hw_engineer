# Implementation plan

1. Implement the physically addressed cache array and controller against Intel 240440-002. The transaction model now covers replacement, line fills, write-through and invalidation.
2. Bring up the shared x86 execution engine and internal x87 with the i486 reset profile and first instruction deltas. The protected-mode profile includes TLB replacement, page controls, write protection and scalar alignment checks and locked page-table rereads. Extend composite alignment, diagnostic registers and remaining exception semantics. Verify the full integer and floating-point behavior against independent traces.
3. Extend the 32-bit native sequencer with remaining arbitration timing, write buffering, PLOCK# for processor-issued multiword operands and BIST. Use Intel’s timing diagrams to qualify pin-level behavior.
4. Run an authentic i486 BIOS and DOS regression with exact instruction addresses. Qualify the integrated design with native bus and physical-hardware evidence.
