# Intel 8085 Specification

**First introduced: 1976** (Intel *MCS-80/85 Family User's Manual*, Order No. `9800301E`; *8085A/8085AH Data Sheet*, Order No. `231718-002`).

## 1. Overview & Differences vs Intel 8080

The Intel 8085 is an 8-bit NMOS microprocessor object-code compatible with the documented Intel 8080 instruction set, adding:
- Single +5V operation, internal clock generator (`X1/X2` ÷ 2 → `CLK OUT`), and synchronized `RESET IN#` / `RESET OUT`.
- Two new instructions:
  - **`20h` `RIM` (Read Interrupt Mask):** `A <= {SID, I7.5, I6.5, I5.5, INTE, M7.5, M6.5, M5.5}` (flags unaffected).
  - **`30h` `SIM` (Set Interrupt Mask):**
    - `A[6] (SDE) == 1` → `SOD <= A[7] (SOE)`
    - `A[4] (R7.5) == 1` → clears internal `RST 7.5` rising-edge flip-flop (`I7.5 <= 0`)
    - `A[3] (MSE) == 1` → `{M7.5, M6.5, M5.5} <= A[2:0]`
    - Flags unaffected.
- Serial I/O pins: `SID` (input sampled by `RIM`) and `SOD` (latched output written by `SIM`).
- Expanded interrupt controller, strict fixed priority: **`TRAP > RST 7.5 > RST 6.5 > RST 5.5 > INTR`**:
  - **`TRAP`** (`trap_i`): non-maskable, rising-edge AND high-level sensitive (latched on rising edge, cleared on acknowledge, cannot re-trigger while held HIGH). Vector `0024h`. Disables `INTE` on acknowledge.
  - **`RST 7.5`** (`rst75_i`): maskable by `M7.5`, rising-edge latched (latched even while masked or `INTE=0`). Cleared on acknowledge, `SIM` with `R7.5=1`, or reset. Vector `003Ch`.
  - **`RST 6.5`** (`rst65_i`): maskable by `M6.5`, high-level sensitive. Vector `0034h`.
  - **`RST 5.5`** (`rst55_i`): maskable by `M5.5`, high-level sensitive. Vector `002Ch`.
  - **`INTR`** (`intr_i`): maskable by `INTE`, high-level sensitive. External device injects instruction (e.g. `RST n` or `CALL`) during `INTA#`.
- Multiplexed address/data bus: `AD7:0` (`A7:0` during `T1` when `ALE=1`, `D7:0` during `T2..T3`), `A15:8`, `ALE`, `RD#`, `WR#`, `IO/M#`, `S1:S0` (`00` Halt, `01` Write, `10` Read, `11` Fetch/Op), `INTA#`, `HOLD`, `HLDA`, `READY`.

## 2. Reset State (`reset_in_n_i == 0`)

- `PC = 0000h`
- `INTE = 0`, `EI_DELAY = 0`
- `M7.5 = 1`, `M6.5 = 1`, `M5.5 = 1` (all RSTx.5 interrupts masked)
- `I7.5 = 0` (RST 7.5 flip-flop cleared), `TRAP` latch = `0`
- `SOD = 0`
- `HLDA = 0`, `HALT = 0`
- `RESET OUT = 1` while internal reset is active (`CLK OUT = 0` while `reset_in_n_i == 0`)

## 3. Native Pin Interface (`intel_8085_chip`)

- **Clock & Reset:** `x1_i`, `clk_out_o`, `reset_in_n_i`, `reset_out_o`
- **Multiplexed Bus:** `ad_i[7:0]`, `ad_o[7:0]`, `ad_oe_o`, `a_hi_o[7:0]`, `a_hi_oe_o`, `ale_o`, `rd_n_o`, `rd_oe_o`, `wr_n_o`, `wr_oe_o`, `io_m_o`, `io_m_oe_o`, `s_o[1:0]`, `s_oe_o`, `inta_n_o`, `ready_i`, `hold_i`, `hlda_o`
- **Interrupts & Serial:** `trap_i`, `rst75_i`, `rst65_i`, `rst55_i`, `intr_i`, `sid_i`, `sod_o`
- **Observability (Verification):** `inte_o`, `halted_o`, `retire_o`, `fault_o`, `pc_o[15:0]`, `sp_o[15:0]`, `regs_o[55:0]`, `flags_o[7:0]`, `mask_o[2:0]`, `pend_o[2:0]`

## 4. Assumption Ledger

| ID | Choice & Rationale |
| --- | --- |
| A1 | **GPR / SP / Flags reset state:** Unspecified by Intel; preserved across reset in `intel_8085.sv` (initialized by software, matching 8080/8085 manuals). |
| A2 | **Undocumented 8085 opcodes:** `08h`, `10h`, `18h`, `28h`, `38h`, `CBh`, `D9h`, `DDh`, `EDh`, `FDh` keep canonical 8080 behavior (`NOP`/`JMP`/`RET`/`CALL`) in this baseline; undocumented 8085-only ops (`DSUB`/`ARHL`/`RDEL`/`LDHI`/`LDSI`/`RSTV`/`SHLX`/`JNK`/`LHLX`/`JK`) and flags `X5`/`V` are out of scope for this release. |
| A3 | **Analog/Electrical timing:** Analog rise/fall times, `X1/X2` crystal oscillation, and sub-state pin skew are outside the synchronous digital RTL contract; `CLK OUT = X1 / 2` and T-state order (`T1` ALE → `T2` RD#/WR# → `TW` READY wait → `T3` latch) match the digital datasheet protocol. |
| A4 | **TRAP behavior:** Edge-and-level sensitive per Intel 8085A datasheet: `trap_latch` sets on a rising edge of `trap_i`, clears upon acknowledge, and cannot re-latch while `trap_i` remains HIGH. |
| A5 | **PSW reserved bits:** Bits 5 and 3 read `0`; bit 1 reads `1` (`{S,Z,0,AC,0,P,1,CY}`), matching documented 8080/8085 `PUSH PSW` / `POP PSW`. |
| A6 | **Physical validation:** Digital RTL is verified against independent 8080 oracle & real historical CP/M CPU tests plus directed 8085 feature/pin tests, formal proofs, UVM, and synthesis; physical silicon probing is out of scope. |
