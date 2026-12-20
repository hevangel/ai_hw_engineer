# Specification: AMD Am29040 — Two-Bus RISC Microprocessor with I-Cache, D-Cache & Hardware Multiplier

**Status: derived.** Member delta against the [Am29030 specification](../../am29030/spec/spec.md),
derived from *Am29040 Data Sheet* (Pub. # `18459` Rev. B, June 1995) and
*Evaluating and Programming the 29K RISC Family* (1995).

## 1. Device Identity and Delta vs Am29030

- **First documented**: `1994*` (Am29040 announced 1994; datasheet Pub. # `18459` Rev. B, June 1995; exact launch month unestablished).
- **Speed**: 33, 40, 50 MHz (up to 66.8 VAX MIPS sustained at 50 MHz); pin- and bus-compatible with Am29030/Am29035.
- **8-Kbyte 2-way I-Cache** (`amd_am29030_icache #(.IS_29035(0))`) + **4-Kbyte 2-way Data Cache** (`amd_am29040_dcache`, 128 sets × 2 ways × 4 words, write-through, read-allocate).
- **Hardware 32×32 Integer Multiplier** (`HAS_HW_MUL = 1` in `amd_am29000`): directly executes `MULTIPLY` (`0xE0`), `MULTIPLU` (`0xE2`), `MULTM` (`0xDE`), and `MULTMU` (`0xDF`) with `INTE` (`sr161`) overflow trap support.
- **JTAG**: IEEE 1149.1 TAP, `IDCODE = 32'h0002_9040`; `CFG.PRL = 8'h80`.

## 2. Assumption Ledger

- **ASSUMPTION-01..06, 030-01..02**: Inherited from Am29000 / Am29030 specs.
- **ASSUMPTION-040-01**: Single synchronous `clk`; DLL, clock-doubling, and Snooze/Sleep power-gating modeled at 1× core clock.
- **ASSUMPTION-040-02**: 4-KB D-cache operates in write-through, read-allocate mode for cacheable word accesses (`dreqt==2'b00`, `opt==3'b000`, `lock_n==1`); I/O, ROM, sub-word, and locked accesses bypass D-cache.
