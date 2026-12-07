# First pipeline verification

Run the assembled ROM from the architectural reset vector. Hold an
old-path fetch through a far jump and check that the returned bytes are
discarded. Check a later short jump to an unaligned target and verify
that wrong-path instructions leave no architectural side effects.

Count each retirement in a warm run of twelve NOPs followed by four
dependent register ADDs. Require consecutive clocks throughout the
sequence and verify the forwarded register value. Check that an immediate
write to the base register introduces one address-generation bubble
for the succeeding load. Hold the data response and measure the
32-byte prefetch high-water mark.

Fill the four posted-write entries with a stalled data port and check
FIFO order for six writes. A following load must wait for all older
writes and return the final stored value. Check HLT after all older
writes have completed. In a second boot, check that an unsupported
instruction preserves its PC and suppresses the younger instruction.

Keep the earlier reference simulation, firmware and OS evidence
with the transaction reference. Requalify those workloads when the
pipelined core supports their instructions and interfaces.
