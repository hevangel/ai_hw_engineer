# Linux bring-up checks

Run the same pinned media and test init on both processors. Observe
protected mode, active paging and a ring 3 code selector. Check that Linux
uses timer IRQ0 and primary ATA IRQ14 and reads the root disk through its
own driver. At PID 1, check a file read, demand paging across two pages,
fork and wait status, and copy-on-write isolation between parent and child.
Require the archived shell to run `uname -r` and `uname -m`, report
`1.2.13` and the correct processor, and print the success marker after exec.

Run each affected chip's existing regression when changing its RTL.
The later i486 FreeDOS regression covers the same ATA fixture in polled
mode with the firmware's 16-bit transfer code.
