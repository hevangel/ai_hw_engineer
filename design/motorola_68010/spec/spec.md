# Specification: Motorola MC68010

## 1. Overview

The **Motorola MC68010** (announced **1982**) is the direct successor to
the MC68000 and the first member of the 68k family with full virtual
memory and virtualization support. It keeps the MC68000 user ISA intact
while adding control registers (`VBR`, `SFC`, `DFC`), privileged
`MOVEC`/`MOVES`, `RTD #d16`, unprivileged `MOVE from CCR`, privileged
`MOVE from SR`, `BKPT #n`, and the Format `$0` exception stack frame
with `RTE` format checking.

This design extends the repo's verified MC68000 architectural core
(`design/motorola_68000/src/motorola_68000.sv`, 1,000,058 / 1,000,060
SingleStepTests 680x0 vectors passing) with the MC68010 architectural
additions on a functional big-endian transaction bus.

## 2. MC68010 Additions over MC68000

- **Control registers**:
  - `VBR` (32-bit, reset `0`): Vector Base Register; all exception vector
    reads fetch from `VBR + {vec, 2'b00}`.
  - `SFC` (3-bit, reset `0`): Source Function Code (`fc_o` during `MOVES`
    reads).
  - `DFC` (3-bit, reset `0`): Destination Function Code (`fc_o` during
    `MOVES` writes).
- **New / modified instructions**:
  - `MOVEC Rc, Rn` / `MOVEC Rn, Rc` (`0100_1110_0111_101d`, privileged):
    supports `SFC` (`0x000`), `DFC` (`0x001`), `USP` (`0x800`), `VBR`
    (`0x801`). Unsupported `Rc` encodings trap as Illegal Instruction
    (vector 4).
  - `MOVES.B/W/L` (`0000_1110_ss_eeeeee`, privileged): moves between
    `Rn` (`Dn`/`An`) and `<ea>` using `SFC` on reads and `DFC` on writes.
  - `RTD #d16` (`0100_1110_0111_0100`): pops 32-bit `PC` from `(A7)+` and
    adds sign-extended `d16` to `A7`.
  - `MOVE from CCR` (`0100_0010_11_eeeeee`): unprivileged; writes
    `{8'h00, SR[7:0]}` (actually `{8'h00, 3'b000, X, N, Z, V, C}`).
  - `MOVE from SR` (`0100_0000_11_eeeeee`): **privileged** on MC68010
    (traps to vector 8 when `SR.S == 0`).
  - `BKPT #0..7` (`0100_1000_0100_1nnn`): triggers Illegal Instruction
    (vector 4) on MC68010.
- **Exception stack frame (Format `$0`)**:
  - Group 1/2 exceptions push 4 words: `Format/Vector` word
    (`{4'h0, 2'b00, exc_vec, 2'b00}`), `PC` (long), `SR` (word).
  - `RTE` pops `SR`, `PC`, and `Format/Vector` word; if
    `fmt[15:12] != 4'h0`, raises Format Error (vector 14).
  - Vector lookup address: `VBR + {24'd0, exc_vec, 2'b00}`.

## 3. Interfaces

Same functional big-endian transaction bus as `motorola_68000`, plus:

| Port | Direction | Width | Description |
|------|-----------|-------|-------------|
| `fc_o` | output | 3 | Function code (`SFC`/`DFC` during `MOVES`, else `{sr[FS], 2'b01}` data / `{sr[FS], 2'b10}` prog) |

## 4. Assumption Ledger

- `ASSUMPTION:` MC68010 loop mode (`DBcc` single-word prefetch loop) is
  architecturally transparent and not modeled separately on the
  functional transaction bus.
- `ASSUMPTION:` Group 0 Bus/Address Error continuation frames (Format
  `$8`, 29 words) are scoped out; Address Error uses a compact Format
  `$0`-compatible frame in this architectural revision.
- `ASSUMPTION:` `MOVES` reads/writes expose `SFC`/`DFC` on `fc_o` for
  external address-space decoding.
- `ASSUMPTION:` `ipl_n` is tied inactive (`3'b111`) in directed tests.
