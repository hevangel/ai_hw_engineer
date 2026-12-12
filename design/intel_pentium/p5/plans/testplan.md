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
jump and refusal to load CS via MOV. No motherboard is simulated.

## Data and stack checks

Use Unicorn memory hooks to record instruction index, direction, byte
address, size and value of each data transfer. Group repeated STOSW
iterations into one retirement. Compare DS, ES, SS and the cumulative
transfer count after each instruction. Hold the RTL data port stalled for
two clocks per transaction and check its request throughout. Return reads
from testbench RAM populated by accepted writes.

The stack fixture includes distinct segments, unaligned words, PUSH/POP SP,
descending and empty string operations and a call/return pair. The address
fixture stores and reloads a word through all 24 memory ModR/M combinations,
including signed disp8, wrapped offsets and direct disp16. It also checks
segment moves through memory and signed ADD overflow.

## Formatter and vector table

Use the same pinned ROM for data and instruction reads. Compare full DX
port addresses and every emitted byte, including the BIOS build date on
port 0402h. Check the upper halves of all eight registers and 32-bit writes
from REP STOSD. The oracle tracks flags with undefined results across
subsequent instructions until they are defined again. The conditions
fixture checks short and near branches against arithmetic flag patterns,
INC/DEC carry preservation, overflow and masked shift counts.

## Keyboard, RTC and PIC

Run all 8,191 keyboard delay iterations without patching the ROM or
skipping retirements. The Python oracle responds to port commands, while
the RTL testbench independently checks a nine-command sequence and queues
six response bytes. Require all responses consumed. Verify every I/O
event against the trace, including the DX port and returned value. Require
the ten PIC programming writes in order. Model RTC time 12:34:56 BCD and
check the resulting tick count via the memory trace. Separately test
signed and unsigned multiply, shift counts, register halves and DX input.

## PCI and optional VGA header

Compare byte, word and dword I/O widths and payloads. Both traces probe
an empty PCI bus using CF8h and CFCh. With P5_VGA_ROM set, load the
pinned 32 KiB ROM as data at C0000h in both memories. Check both signature
comparisons and entry to the checksum routine. Without it, check the
missing-signature branch. Neither path yet executes VGA firmware.
