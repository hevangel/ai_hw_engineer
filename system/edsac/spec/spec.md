# EDSAC · functional target

[Issue 505](https://github.com/hevangel/ai_engineer/issues/505) · [Starting reference](https://www.dcs.warwick.ac.uk/~edsac/Home.html)

Serial binary stored-program computer with mercury delay-line memory and paper-tape I/O. Cambridge researchers wanted a shared calculating service. Short orders travelled on punched tape and numbers circulated as pulses in mercury tanks.

## Assumptions and limits

Initial Orders 1 and Squares. The reader accepts five-channel symbols. Short arithmetic, long transfer, shifts and printing run in RTL. No delay-line timing or general long arithmetic. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://www.dcs.warwick.ac.uk/~edsac/Home.html) · [Program listing](https://github.com/nishio/EDSAC-on-browser/blob/b1a1c06db81dbce89a15cc6179f57529033b351f/square.txt)

The model allocates 1,024 words of 17 bits. Reset starts the loader at order 0. Unlisted words are zeroed by the host bench. The console watches location 77. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

The 31 [Initial Orders](https://github.com/nishio/EDSAC-on-browser/blob/b1a1c06db81dbce89a15cc6179f57529033b351f/initial_order.txt) read 348 frames in 3,392 orders. All 92 loaded words match the linked listing before execution. The test compares all 100 printed triples against n, n² and 2n−1 and repeats with a limit of ten. Teleprinter decoding handles the digits and spacing in that program only.

## Reader and bootstrap

Maintenance addresses 1024–2047 select a separate paper reader. Each row has five data bits. A sixth simulation flag marks exhaustion. I reads one symbol into the low bits of a word. The host maps digit keys to their equivalent five-bit characters and strips whitespace. The example matches the first 348 bytes of the [Squares tape](https://github.com/hrvach/EDSAC/blob/bc62d4559bbcd5029c83de8b640ae2cd336d5a1a/software/squares_e0.tap). Trailing padding is omitted.

The order at 10 stores the two halves of the accumulator in 0 and 1. Orders 11–20 accumulate decimal digits with multiply and shift. Order 25 deposits the assembled order and is itself incremented by orders 26–28. The first user order T123S sets the limit. Control falls through to 31 after loading 122. The [binary reference](../tb/squares.json) is only read by tests. A truncated tape raises a fault on the first read past the end.
