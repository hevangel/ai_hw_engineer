# DEC CFPA 78134 (`DC513` / `DC581`) Specification

## 1. Purpose and Scope

Synthesizable SystemVerilog model of the DEC CVAX Floating Point Accelerator
**CFPA 78134 (`DC513` / `DC581`)** executing VAX `F_floating` (32-bit),
`D_floating` (64-bit), and `G_floating` (64-bit) arithmetic, conversions,
`EMOD*`, and signed integer `MULL`/`DIVL`/`EMUL`/`EDIV`.

Primary sources:
- McLellan, Wolrich, & Wodlowski, *Development of the CVAX Floating Point Chip*, *DTJ* No. 7, Aug 1988, pp. 109–120.
- DEC *VAX Architecture Reference Manual* (`EY-3459E-DP`, 1987), Ch. 2–3.
- Bob Supnik, *CVAX (1987)* (note discrepancy: 34K/60K transistors on Supnik's page vs 65K in *DTJ* No. 7).

## 2. Microarchitectural Differentiators vs MicroVAX 78132

- **16-bit/cycle radix-16 multiply:** `dec_78134_muldiv` consumes 16 multiplier bits per cycle (`64 × 16` partial product accumulated into a 128-bit right-shift register), completing a full 64×64 multiplication in **4 clock cycles**.
- **2-bit/cycle radix-4 restoring divide:** performs two restoring trial-subtract steps per cycle, completing a 128÷64 quotient in **32 clock cycles**.

## 3. VAX Floating-Point Format & SIMH-Verified Edge Rules

- Middle-endian `F` (8b exp, bias 128, 23b explicit frac), `D` (8b exp, bias 128, 55b explicit frac), `G` (11b exp, bias 1024, 52b explicit frac).
- Dirty zero (`E=0, S=0`) treated as `0.0` input and canonicalized to `0`.
- Reserved operand (`E=0, S=1`) raises `FTRAP_RESOP` without updating NZVC.
- Rounding: round half away from zero (biased rounding).
- `EMODF`/`EMODD` use 8-bit `mulrx` in `op_c[7:0]`; `EMODG` uses 11-bit `mulrx` **MSB-aligned in `op_c[15:5]`** (verified on SIMH `/usr/bin/vax` KA655).
- `CVT{F,D,G}{B,W,L}` overflow writes low truncated bits for `1 <= exp <= 87` and sets `V=1`.
- `FOVF` and `FUVF` (when `fu_en=1`) clear `Z=0` (`cc = 0000`) on SIMH fault frames.
- `EDIV` non-div0 overflow writes `{32'd0, op_b[31:0]}` to quotient, `0` to remainder, and sets `{op_b[31], op_b[31:0]==0, 1, 0}`.

## 4. Coprocessor Interface

- Inputs: `clk`, `rst_n`, `cmd_valid`, `cmd_op[5:0]`, `cmd_fmt[1:0]`, `op_a[63:0]`, `op_b[63:0]`, `op_c[31:0]`, `fu_en`, `iv_en`
- Outputs: `cmd_ready`, `resp_valid`, `res_lo[63:0]`, `res_hi[31:0]`, `cc_nzvc[3:0]`, `trap_code[3:0]`

## 5. Assumption Ledger

| ID | Unpinned detail | Assumption | Verification |
| --- | --- | --- | --- |
| `A-CFPA-1` | Dedicated physical CPU–FPA control bus pins | Abstracted to synchronous valid/ready command-response port | Formal handshake + integrated CVAX CPU tests |
| `A-CFPA-2` | Transistor-count reporting difference | Documented honestly (`34K/60K` Supnik vs `65K` *DTJ* No. 7) | Primary-source citation |
| `A-CFPA-3` | Exact internal pipeline latency | 4-cycle radix-16 mul and 32-cycle radix-4 div; outputs bit-exact | `dec_78134_muldiv` formal bound + TB cycle assertion + SIMH |
| `A-CFPA-4` | `POLYF`/`D`/`G` intermediate precision | Horner loop in `dec_78034` using CFPA `MUL`/`ADD` primitives | Verified vs SIMH KA655 |
