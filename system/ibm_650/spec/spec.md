# IBM 650 · functional target

[Issue 513](https://github.com/hevangel/ai_engineer/issues/513) · [Starting reference](https://opensimh.org/simdocs/i650_doc.html)

Bi-quinary decimal magnetic-drum computer with rotational-latency-aware addressing. Punched-card offices needed affordable arithmetic. The next instruction had its own address so a programmer could choose a spot approaching the drum head.

## Assumptions and limits

Two thousand ten-digit BCD words. Operations 00, 01, 10, 11, 15, 19, 20, 21, 44, 60, 65 and 71. Positive multiplication and two-word punch. Subtraction uses modular ten’s complement. No sign hardware, card transport timing or distributor. The issue supplies the date and historical target. The panel is an interpretation. Primary manual and timing review remain open.

The system has no separate processor chip or ROM. Synchronous active-low reset clears control state. The host deposits the image through the maintenance port with execution disabled. One rising edge advances one order or transport step. Locations are zero based. The image in host/panel.json defines the initial program, data and observation address. The read port exposes the selected word without consuming a step.

## Image and connections

[Historical starting point](https://opensimh.org/simdocs/i650_doc.html) · [Simulator opcode reference](https://github.com/simh/simh/blob/master/I650/i650_defs.h)

The model allocates 2,000 words of 40 bits. Reset loads the exercise at order 0. Unlisted words are zeroed by the host bench. The console watches location 12. The hardware exposes a 96-bit zero-extended observation bus, a 16-bit order counter, stop and fault. The low display bits feed the waveform.

The test relocates the first operand to slot 1. Avoiding one extra rotation reduces the count from 122 to 72 while retaining the decimal answer 42. The scheduling demonstration uses original input. The second demonstration adapts a simulator example.

## Second image and card output

The [symbolic program](https://github.com/simh/simh/blob/5e8db0018aaae10be045bb7165a212cdc85d9ceb/I650/sw/soap/soap_example_1_src.txt) specifies entry 1000 and punch words 27–28. The numeric image in [panel.json](../host/panel.json) uses a transfer at 0 and orders 1000–1013 in source order. Constants ONE, XMAX and I01 occupy 40–42. A, B and C occupy 43–45. The unused negative examples are omitted. The 9999 exit is replaced with a stop at 1014.

RAU 8002 moves the old lower half into the upper half and clears the lower half. MPY uses repeated BCD addition and decimal shifting with the drum advancing throughout. A zero test of the upper half implements NZU after subtracting XMAX. AU then adds 101 to restore x + 1. PCH samples adjacent words on successive drum steps. Display bit 80 strobes a pair of ten-digit BCD words in bits 79–40 and 39–0. The browser keeps up to 200 cards. The punch diagram omits unused columns and sign rows.

The drum advances one slot per edge. Access waits depend on address modulo 50. Instruction execution delays and the card feed mechanism remain approximate. BCD arithmetic represents digit values without reproducing the bi-quinary hardware.
