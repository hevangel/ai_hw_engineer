# Generic Pentium verification

## RTL

From the repository root run
`(cd system/_socket_pc && ./build_rtl.sh && python3 -m unittest test_rtl)`.
Verilator 5.032 passed 4 CPU and ISA slot combinations on this board.
The test reads text RAM after reset and checks the CPU signature, RAM
calculation, ISA loopback, AdLib presence, keyboard echo, configuration
lock and 256-clock VCD. Chromium also exercised reset, card changes,
trace download, mobile layout and a switch to QEMU. The 5.032 build
evaluates a register index into a local temporary in the generated copy
of the 386 core to avoid a compiler crash. No chip sources are modified.

## QEMU

Run `(cd system/_socket_pc && python3 -m unittest test_pc)`.
QEMU 10.0.13 with its packaged SeaBIOS booted the local GNU binutils build
of [probe.S](../../_socket_pc/probe.S). The tests read text from guest VGA
memory at B8000, compare vendor, family, model, x87 and MMX flags for each
CPU, inspect installed QEMU devices, check PNG output, inject a key and
verify power-off and configuration rejection. A second sweep boots every
offered card combination with the default processor.

In Chromium the panel booted Intel Pentium MMX, echoed input, locked the selectors,
opened the tutorial and allowed changes after shutdown. The screenshot in
the README records that boot. No external OS, physical timing,
synthesis or formal verification was tested.
