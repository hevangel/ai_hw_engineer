# EDSAC · functional target

[Issue 505](https://github.com/hevangel/ai_engineer/issues/505) · [Starting reference](https://www.dcs.warwick.ac.uk/~edsac/Home.html)

Serial binary stored-program computer with mercury delay-line memory and paper-tape I/O. Cambridge researchers wanted a shared calculating service. Short orders travelled on punched tape and numbers circulated as pulses in mercury tanks.

## Assumptions and limits

Preloaded Squares at 31 with constant P1S at 4. Short orders A S T U H V L R E G O Z, 71-bit accumulator. No Initial Orders loader, long arithmetic or delay timing. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://www.dcs.warwick.ac.uk/~edsac/Home.html) · [Program listing](https://github.com/nishio/EDSAC-on-browser/blob/b1a1c06db81dbce89a15cc6179f57529033b351f/square.txt)

The model allocates 1,024 words of 17 bits. Reset loads the exercise at order 31. Unlisted words are zeroed by the host bench. The console watches location 77. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

The image transcribes the linked Squares binary rows 31–122. Location 4 contains P1S left by the bootstrap. The test compares all 100 printed triples against n, n² and 2n−1 and repeats with a limit of ten. Teleprinter decoding handles the digits and spacing in that program only.
