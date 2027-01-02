# MicroVAX 78132 (`DC337`) Floating-Point Coprocessor Specification

## 1. Purpose and Scope

Synthesizable SystemVerilog model of the DEC MicroVAX 78132 (`DC337` /
`78132-GA`) floating-point accelerator (FPA) implementing the VAX `F_floating`
(32-bit), `D_floating` (64-bit), and `G_floating` (64-bit) data types plus
accelerated 32-bit signed integer multiply and divide operations.

Primary normative sources:
- DEC *VAX Architecture Reference Manual* (`EY-3459E-DP`, 1987), Chapters 2–3.
- Bidermann et al., *The MicroVAX 78132 Floating Point Chip*, *Digital Technical Journal*, 1(2), March 1986, pp. 25–37.

## 2. VAX Floating-Point Data Formats (Middle-Endian)

VAX stores floating-point words as 16-bit little-endian words arranged from
most-significant word (`w0`) at the lowest byte address to least-significant
word (`w1` or `w3`) at the highest byte address. In a 32-bit register/bus word,
`lo32 = {w1, w0}` and for 64-bit operands, `hi32 = {w3, w2}`.

| Format | Bits | Sign | Exponent | Bias | Explicit Frac | Hidden Bit | Range (approx) |
| --- | ---: | --- | --- | ---: | ---: | --- | --- |
| `F_floating` | 32 | `w0[15]` | `w0[14:7]` (8b) | 128 | `{w0[6:0], w1[15:0]}` (23b) | 1 (`0.5 + f/2^24`) | `0.29×10^-38 .. 1.7×10^38` |
| `D_floating` | 64 | `w0[15]` | `w0[14:7]` (8b) | 128 | `{w0[6:0], w1, w2, w3}` (55b) | 1 (`0.5 + f/2^56`) | `0.29×10^-38 .. 1.7×10^38` |
| `G_floating` | 64 | `w0[15]` | `w0[14:4]` (11b) | 1024 | `{w0[3:0], w1, w2, w3}` (52b) | 1 (`0.5 + f/2^53`) | `0.56×10^-308 .. 0.90×10^308` |

### Value Rules
- **`E == 0, S == 0` (Dirty or Clean Zero):** interpreted as mathematical `0.0` regardless of fraction bits. Stored results are canonicalized to all-zero bits (`0`).
- **`E == 0, S == 1` (Reserved Operand):** triggers `TRAP_RESOP` (floating reserved-operand fault). Output result is untouched / zeroed in interface, caller aborts instruction.
- **Normalized finite (`E > 0`):** `value = (-1)^S * 2^(E - bias) * (1.frac_bits) * 2^(-1)` (i.e. significand `m` in `[0.5, 1.0)`, normalized with MSB bit at `0.5`).
- **Rounding:** VAX uses **round half away from zero** (biased rounding: add `0.5 ULP` to magnitude and truncate). No subnormals, NaNs, or infinities exist in VAX floating point.
- **Overflow:** post-rounding biased exponent exceeds `255` (`F`/`D`) or `2047` (`G`) → `TRAP_FOVF` (floating overflow fault; `V` / trap).
- **Underflow:** post-rounding biased exponent `<= 0` → result flushed to canonical `0.0` with `Z=1, N=0, V=0`; if `fu_en` (`PSL<FU>`) is set, raise `TRAP_FUVF` (floating underflow trap).
- **Divide by zero:** divisor has `E == 0, S == 0` → `TRAP_FDIVZ` (floating divide-by-zero fault).

## 3. Supported Operations (61 FPU + 9 Integer Class)

Executed via the command enum in `dec_78132_pkg.sv` (two-operand forms in the CPU
wrapper handle three-operand forms by invoking the same core operation):

- **Floating arithmetic (`F`, `D`, `G`):** `ADD`, `SUB`, `MUL`, `DIV`
- **Floating compare/test/move (`F`, `D`, `G`):** `CMP` (sets `N, Z`, clears `V, C`), `TST`, `MOV`, `MNEG`
- **Conversions:** `CVTBF`, `CVTWF`, `CVTLF`, `CVTBD`, `CVTWD`, `CVTLD`, `CVTBG`, `CVTWG`, `CVTLG`, `CVTFB`, `CVTFW`, `CVTFL`, `CVTRFL`, `CVTDB`, `CVTDW`, `CVTDL`, `CVTRDL`, `CVTGB`, `CVTGW`, `CVTGL`, `CVTRGL`, `CVTFD`, `CVTDF`, `CVTFG`, `CVTGF`
- **Extended multiply / integerize:** `EMODF`, `EMODD`, `EMODG` (accepts 8-bit `F`/`D` extension bits in `op_c[7:0]` or 11-bit `G` extension bits MSB-aligned in `op_c[15:5]`, verified against SIMH `/usr/bin/vax`; outputs signed 32-bit integer part in `res_hi` and normalized fractional part in `res_lo`)
- **Integer accelerations:** `MULL` (signed 32×32 → 32 + overflow), `DIVL` (signed 32÷32 → 32 + div0/overflow), `EMUL` (signed `a*b + c` → 64-bit), `EDIV` (signed 64÷32 → 32-bit quotient + 32-bit remainder + overflow/div0)

Note: Three-operand `ADDx3`/`SUBx3`/`MULx3`/`DIVx3`, `ACBx`, and `POLYx` are
sequenced by the host CPU (`dec_78032`) using the 78132 primitive ops, matching
the architectural division where the CPU handles specifier evaluation and stack/memory
writes while the 78132 performs arithmetic and rounding.

## 4. Coprocessor Interface Contract

Synchronous active-low reset (`rst_n`), single clock (`clk`):
- Request: `cmd_valid`, `cmd_ready`, `cmd_op[5:0]`, `cmd_fmt[1:0]` (`0=F`, `1=D`, `2=G`), `op_a[63:0]`, `op_b[63:0]`, `op_c[31:0]`, `fu_en`, `iv_en`
- Response: `resp_valid` (1-cycle pulse), `res_lo[63:0]`, `res_hi[31:0]`, `cc_nzvc[3:0]`, `trap_code[3:0]` (`0=NONE`, `1=RESOP`, `2=FOVF`, `3=FDIVZ`, `4=FUVF`, `5=IOVF`, `6=IDIVZ`)
- Condition codes: `C` is always `0` for floating ops (except reserved operand does not update NZVC). `N, Z` reflect the packed result (`Z=1, N=0` for zero). `V` reflects integer truncation overflow on `CVT*B/W/L`, `CVTR*L`, `EMOD*`, `MULL`, `DIVL`, `EDIV`.

## 5. Assumption Ledger

| ID | Behavior not pinned by pins/timing sheet | Assumption | Verification |
| --- | --- | --- | --- |
| `A-FPU-1` | External 4-phase 40 MHz DAL/coprocessor wire protocol | Abstracted to a synchronous valid/ready command-response port (`dec_78132`) | Formal handshake + integrated CPU tests |
| `A-FPU-2` | Internal microcode step count / pipeline latency | Iterative multi-cycle shift-add multiply & restoring divide; exact bit result & flags match VAX ISA | Differential check vs SIMH `vax` |
| `A-FPU-3` | `CVT*` integer overflow result bits | Low 8/16/32 bits of truncated value written, `V=1` set (matches VAX ARM Ch. 3 & SIMH) | Differential check vs SIMH `vax` |
| `A-FPU-4` | `POLYF`/`POLYD`/`POLYG` intermediate precision | Evaluated via Horner loop using 78132 `MUL` and `ADD` primitives inside host CPU sequencer; note `POLYD`/`POLYG` exact extra guard bits vs `MUL`+`ADD` rounded intermediate flagged in report if SIMH differs on extreme ties | Differential check vs SIMH `vax` |
| `A-FPU-5` | `F`/`D`/`G` dirty zero (`E=0, S=0, frac!=0`) | Treated as `0.0` input, canonicalized to `0` on `MOV`/`ADD`/`MUL`/etc. | Formal + SIMH `vax` vectors |
