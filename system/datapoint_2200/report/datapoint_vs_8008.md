# Datapoint 2200 Version I and Intel 8008

The 8008 implements the 2200's instruction set. This compares the two as
machines and as code, using this repository's RTL for both.

## Code by code

`python3 tests/compare_8008.py` runs each of the 256 codes 200 times from the
same random state on the [8008 RTL](../../../design/intel_mcs8/intel_8008/) and
on the 2200 model that the 2200 RTL is held equal to, and compares registers,
flags, P, call/return, halt and memory.

| Result | Codes | Which |
|---|---|---|
| identical | 122 | loads, immediate loads, jumps, calls, returns, rotates 002 and 012, halts, input 101 and the external commands |
| same but for the parity flag | 72 | every arithmetic, logical and compare code |
| 8008 only | 56 | increment and decrement, 022 and 032 (rotate through carry), 076 (store immediate), RST, INPUT from ports other than 101, and repeated encodings of jump, call and return |
| undocumented in both | 6 | 042 052 062 070 071 072 |
| different operation | 0 | |

**Parity is inverted.** The 1971 programmer's manual sets the flag for an odd
number of ones, and the board netlist agrees. The MCS-8 manual sets it for an
even number. The same conditional codes therefore branch the other way: a 2200
program that tests parity needs those codes exchanged on an 8008.

"8008 only" means the 1971 manual does not define the code. The board does
something for each of them, and the RTL reproduces it, but nobody documented it.
The external commands match only inside the processor. On the 2200, codes 121 to
177 are named commands to one addressed device; on the 8008 they are 24 output
ports.

## Structure

| | 2200 Version I | 8008 |
|---|---|---|
| Built from | 117 TTL packages on the processor board and 22 on the decoder board (netlist count), plus memory boards | one PMOS chip, 18 pins |
| Data path | one bit, added in gates and multiplexers | eight bits |
| Registers | 74164 shift registers | dynamic RAM cells |
| Memory | 2K to 8K in 512-bit recirculating shift registers | up to 16K, random access |
| P | 13 bits | 14 bits, one of the eight address registers |
| Return addresses | 15 (16 words, one of them scratch) | 7 |
| Interrupts | none | one, with an injected instruction |
| Input and output | one device addressed by command, then status or data | 8 input and 24 output ports |

## Time

From one fetch to the next, computed by the same script. The 2200 range is the
wait for its memory to come round. The 8008 figures count states at 500 kHz,
4 µs each, with no wait states.

| Instruction | Code | 2200, µs | 8008, µs |
|---|---|---|---|
| load register | 301 | 16 | 20 |
| add register | 201 | 16 | 20 |
| load immediate | 006 | 16 | 32 |
| load from memory | 307 | 528 | 32 |
| store | 370 | 528 | 28 |
| jump | 104 | 24–537 | 44 |
| call | 106 | 24–537 | 44 |
| return | 007 | 16–528 | 20 |
| conditional jump | 110 | 24–537 | 36–44 |

The serial machine is a little faster on register work, because the next
instruction is already arriving from the shift registers. It is some 16 times
slower on every memory reference, because it must wait a whole revolution to
return to the next instruction.

## Order of events

According to [Ken Shirriff's account](https://www.righto.com/2023/08/datapoint-to-8086.html),
Computer Terminal Corporation designed the instruction set, asked Intel and
Texas Instruments for a chip, and shipped the TTL machine without one. The dates
fit: the 2200's reference manual says early 1970, its programmer's manual is
from August 1971, and [Intel](https://www.intel.com/content/www/us/en/history/virtual-vault/articles/the-8008.html)
introduced the 8008 in April 1972.

Not compared: electrical behaviour, the 8008-1's faster clock, and Version II
of the 2200, whose parallel processor and extra instructions are outside this
system.
