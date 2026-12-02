# Am29C332 digital specification

Primary contract: AMD *Am29C332 CMOS 32-Bit Arithmetic Logic Unit* (**Advance Information**, Publication #09288, Rev. C, Amendment /0, January 1988), pages 2-37..2-93 of the 1988 *Am29C300/29300 Data Book* ([bitsavers scan](https://www.bitsavers.org/components/amd/bitslice/1988_AMD_32-Bit_Microprogrammable_Products_Am29C300_29300_Data_Book.pdf)).

The CMOS member of the Am29300 32-bit ALU implements the identical digital pinout, register state, and instruction semantics as the bipolar [Am29332](../am29332/spec/spec.md):
- 124 defined FORMAT 1 (`00`–`5F`) and FORMAT 2 (`60`–`7F`) instructions across 1-, 2-, 3-, and 4-byte widths plus variable-width field operations.
- Dual 32-bit input buses (`A`, `B`), 32-bit output bus (`Y`) with byte even parity (`PA`, `PB`, `PY`/`PV`), 64-in/32-out funnel shifter, 32-bit priority encoder, mask generator, 32-bit `Q` and `STATUS` registers, `HOLD`, `RS`, `BOROW`, `M/m`, and master/slave (`MSERR`) checking.

Per the series rules, this member shares the [Am29332 RTL](../am29332/src/amd_am29332.sv) and its full verification suite; no RTL is duplicated.

## Assumption ledger

- **ASSUMPTION**: Publication #09288 Rev. C (`January 1988`, Advance Information) documents no functional differences from the bipolar Am29332 (`07995A` + 1988 *Am29C300/29300 Data Book*); `Speed Select` (`-1`, `-2` on pages 2-42 / Ordering Information) denotes AC cycle-time binning only. A future final datasheet altering digital behavior reopens this member.
- CMOS electrical ratings and 110 ns / 80 ns timing limits are outside the digital contract.
