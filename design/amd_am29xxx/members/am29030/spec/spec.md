# Specification: AMD Am29030 — Two-Bus RISC Microprocessor with 8-KB Instruction Cache

**Status: derived.** Member delta against the [Am29000 specification](../../am29000/spec/spec.md),
derived from *Am29030 and Am29035 Data Sheet* (Pub. # `18150` Rev. A, August 1993) and
*Evaluating and Programming the 29K RISC Family* (1995, Section 1.5, Table 5-1).

## 1. Device Identity and Delta vs Am29000

- **First documented**: `1991*` (*Evaluating and Programming the 29K RISC Family*, Section 1.5: "introduced in 1991"; datasheet Pub. # `18150` Rev. A, August 1993; exact launch month unestablished).
- **Speed / Package**: 20/25/33 MHz (26 MIPS at 33 MHz); 145-lead PGA (`CGY145`) / 144-lead Cerquad (`GQD144`).
- **Two-bus interface**: Unified 32-bit Address bus (`a_o`) and multiplexed Instruction/Data bus (`id_in_i`/`id_out_o`/`id_oe_o`) with programmable 16/32-bit data bus and 8/16/32-bit ROM interface (`bus_width_i`).
- **On-chip Instruction Cache**: 8-Kbyte, 2-way set-associative instruction cache (256 sets × 2 ways × 4 words), replacing the 3-bus BTC. Controlled by `CFG.CD` and invalidated by `INV`/`IRETINV`.
- **On-chip 64-entry MMU/TLB**: Retained from `amd_am29000`.
- **JTAG**: IEEE Std 1149.1-1990 5-pin TAP (`TCK`, `TRST_n`, `TMS`, `TDI`, `TDO`), `IDCODE = 32'h0002_9030`.
- **`CFG.PRL`**: `8'h40`.

## 2. Assumption Ledger

- **ASSUMPTION-01..06**: Inherited from [Am29000 spec](../../am29000/spec/spec.md).
- **ASSUMPTION-030-01**: Single synchronous clock domain (`clk`); Scalable Clocking 1×/2× PLL divider is modeled at 1× core clock.
- **ASSUMPTION-030-02**: Narrow 16-bit and 8-bit external accesses assemble/split 32-bit words in big-endian byte order (high half-word / MSB at offset `+0`).
