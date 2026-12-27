# Generic Pentium verification

From the repository root, run `(cd system/_socket_pc && python3 -m unittest)`.
QEMU 10.0.13 with its packaged SeaBIOS booted the local GNU binutils build
of [probe.S](../../_socket_pc/probe.S). The tests read text from guest VGA
memory at B8000, compare vendor, family, model, x87 and MMX flags for each
CPU, inspect installed QEMU devices, check PNG output, inject a key and
verify power-off and configuration rejection. A second sweep boots every
offered card combination with the default processor.

In Chromium the panel booted Intel Pentium MMX, echoed input, locked the selectors,
opened the tutorial and allowed changes after shutdown. The screenshot in
the README records that boot. No external OS, physical timing, HDL
simulation, synthesis or formal verification was tested.
