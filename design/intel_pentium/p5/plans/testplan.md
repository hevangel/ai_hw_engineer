# Code-read simulation

Cross four starting quadwords with both values of internal eligibility,
both KEN# levels at the first transfer, and continuous or delayed BRDY#.
Use Intel 241428-003 tables 6-10 and 6-12 as the oracle, transcribing
the four permutations directly. Vary KEN# after acceptance and drive
distinct beat payloads. Check T1, T2, completion timing, address stability,
single-word placement and the entire line on a fill. Abort a partial
fill, then issue a cache-disabled read at the reset address.

Drive p5_fetch through its bus pins. Check the reset vector, exact bytes,
stalls, line and quadword boundaries, hits with fills disabled, replacement
of three colliding addresses, KEN# denial, reset and redirects during a miss.

## Scalar retirement

Generate independent traces with Unicorn 2.1.4 in 16-bit mode. Its initial
real-mode CS base is F0000h, so alias only the first oracle fetch from
FFFF0h to the P5 physical FFFFFFF0h. Both fetch the same ROM bytes. The
far jump reloads the ordinary real-mode base. Check every retired physical
PC, opcode, next PC, CS:IP, eight low register words, FLAGS (ignore AF on
XOR), and port writes. Require the exact following opcode at every step,
including the final unsupported instruction. Stall I/O before accepting it.

Use port 71h responses 00h and 0Dh for two BIOS paths. The directed
fixture checks high-byte registers, overflow, a backwards rel8, a near
jump and refusal to execute a memory MOV. No motherboard is simulated.
