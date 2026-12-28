# Manchester Mark 1 · functional target

[Issue 506](https://github.com/hevangel/ai_engineer/issues/506) · [Starting reference](https://curation.cs.manchester.ac.uk/computer50/www.computer50.org/mark1/MM1.html)

40-bit stored-program computer introducing index registers (B-lines), CRT memory and drum storage. Searching for primes meant visiting long tables. A B-line changed the address inside an order so a loop could visit another entry without rewriting itself.

## Assumptions and limits

Teaching 20-bit halves with opcode, modifier flag and ten-bit address. Set B, add, store and stop only. One modifier, no drum. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://curation.cs.manchester.ac.uk/computer50/www.computer50.org/mark1/MM1.html)

The model allocates 1,024 words of 40 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 13. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

This is an original teaching input. No period software or manual example has been validated.
