# Am29C325 digital specification

Primary contract: AMD 1988 *Am29C300/29300 Data Book*, "Am29C325 CMOS 32-Bit Floating-Point Processor" (**Advance Information**, pages 4-78..4-132 of [the bitsavers scan](https://www.bitsavers.org/components/amd/bitslice/1988_AMD_32-Bit_Microprogrammable_Products_Am29C300_29300_Data_Book.pdf)).

The CMOS member of the Am29300 floating-point processor implements the identical pin interface and digital behavior as the bipolar [Am29325](../am29325/spec/spec.md):
- Single-cycle IEEE 754 single-precision and DEC F_floating operations (`R PLUS S`, `R MINUS S`, `R TIMES S`, `2 MINUS S`, `INT-TO-FP`, `FP-TO-INT`, `IEEE-TO-DEC`, `DEC-TO-IEEE`) across all four rounding modes and six status flags (`INVALID`, `INEXACT`, `NAN`, `OVERFLOW`, `UNDERFLOW`, `ZERO`).
- Dual 32-bit registered input buses (`R`, `S`), registered 32-bit output bus (`F`), independent `ENR`/`ENS`/`ENF` enables, `FT0`/`FT1` feedthrough controls, `I3`/`I4` feedback multiplexers, and programmable 32-bit two-bus, 32-bit single-bus (`ONEBUS`), and 16-bit (`S16/32`) bus interfaces.
- Package pin compatibility: 145-lead PGA pinout carrying the exact digital signal set of the Am29325, explicitly stated on page 4-78 as *"Pin and functionally compatible with the Bipolar Am29325"*.

Per the series rules, this member shares the [Am29325 RTL](../am29325/src/amd_am29325.sv) and its full verification suite; no RTL is duplicated.

## Assumption ledger

- **ASSUMPTION**: The 1988 Am29C325 chapter is marked Advance Information; every digital function, opcode, I/O mode, flag rule, and pin contract documented on pages 4-78..4-132 matches the bipolar Am29325 contract. Any subsequent final Am29C325 datasheet changing a digital contract reopens this member.
- CMOS electrical specifications, speed grades (including `-1`/`-2` ordering bins listed in the 1988 data book ordering guide), and thermal/power dissipation limits are outside the digital contract.
