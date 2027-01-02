# RCA CDP1802 ("COSMAC") Microprocessor Specification

- **Tracking issue:** `hevangel/ai_engineer#472`
- **Target path:** `design/rca_1802/`
- **First-introduced year:** 1976 (RCA *MPM-201 User Manual for the CDP1802 COSMAC Microprocessor*, 1976)

## 1. Architecture Overview

The **RCA CDP1802** is an 8-bit static CMOS microprocessor featuring:
- **Scratchpad Register File:** 16 × 16-bit general-purpose registers `R[0]`–`R[15]`.
- **Pointers:** 4-bit `P` (selects current program counter `R(P)`), 4-bit `X` (selects data pointer `R(X)`), and 8-bit `T` (saves `{X, P}` on interrupt).
- **Accumulator & Flags:** 8-bit `D`, 1-bit `DF` (carry / no-borrow / shift flag), 1-bit `Q` output flip-flop, 1-bit `IE` interrupt enable (`1` after RESET).
- **External Flags:** 4 active-low inputs `ef_n_i[3:0]` (`EF1`..`EF4`) tested by `B1..B4` and `BN1..BN4`.
- **Operating Modes** (`clear_n_i`, `wait_n_i`):
  - `00` = **LOAD** (holds execution; accepts DMA-IN writes starting at `R[0]`)
  - `01` = **RESET** (`X=0, P=0, Q=0, IE=1, R[0]=0`, clears idle)
  - `10` = **PAUSE** (freezes machine state)
  - `11` = **RUN** (executes instructions; services DMA and interrupts between instructions)
- **State Codes (`sc_o[1:0]`):** `00` = FETCH, `01` = EXECUTE, `10` = DMA, `11` = INTERRUPT.

## 2. Instruction Groups

| Opcode | Mnemonic | Operation |
| --- | --- | --- |
| `00` | `IDL` | Idle until DMA or interrupt |
| `01–0F` | `LDN N` | `D ← M(R(N))` |
| `10–1F` | `INC N` | `R(N) ← R(N) + 1` |
| `20–2F` | `DEC N` | `R(N) ← R(N) - 1` |
| `30–3F` | `BR/BQ/BZ/BDF/B1..B4/NBR/BNQ/BNZ/BNF/BN1..BN4` | Short branch within current 256-byte page (`38` skips 1 operand byte) |
| `40–4F` | `LDA N` | `D ← M(R(N)); R(N)++` |
| `50–5F` | `STR N` | `M(R(N)) ← D` |
| `60` | `IRX` | `R(X)++` |
| `61–67` | `OUT N` | `BUS ← M(R(X)); N_o ← N; R(X)++` |
| `68` | *(undef)* | Treated as 1-byte NOP on CDP1802 |
| `69–6F` | `INP N` | `M(R(X)) ← BUS; D ← BUS; N_o ← N` |
| `70/71` | `RET/DIS` | `{X, P} ← M(R(X)); R(X)++; IE ← 1/0` |
| `72/73` | `LDXA/STXD` | `D ← M(R(X)); R(X)++` / `M(R(X)) ← D; R(X)--` |
| `74/75/77` | `ADC/SDB/SMB` | ALU with carry/borrow (`DF = 1` means carry / no borrow) |
| `76/7E` | `SHRC/SHLC` | Rotate `D` through `DF` |
| `78/79` | `SAV/MARK` | `M(R(X)) ← T` / `T ← {X,P}; M(R(2)) ← T; X ← P; R(2)--` |
| `7A/7B` | `REQ/SEQ` | `Q ← 0` / `Q ← 1` |
| `7C/7D/7F` | `ADCI/SDBI/SMBI` | Immediate ALU with carry/borrow |
| `80–8F` | `GLO N` | `D ← R(N)[7:0]` |
| `90–9F` | `GHI N` | `D ← R(N)[15:8]` |
| `A0–AF` | `PLO N` | `R(N)[7:0] ← D` |
| `B0–BF` | `PHI N` | `R(N)[15:8] ← D` |
| `C0–CF` | `LBR/LBQ/LBZ/LBDF/NOP/LS*/LBN*` | Long branches (2-byte addr), `NOP` (`C4`), long skips (`R(P)+=2`) |
| `D0–DF` | `SEP N` | `P ← N` |
| `E0–EF` | `SEX N` | `X ← N` |
| `F0–F7` | `LDX/OR/AND/XOR/ADD/SD/SHR/SM` | Memory ALU (`SD`: `M(R(X))-D`, `SM`: `D-M(R(X))`) |
| `F8–FF` | `LDI/ORI/ANI/XRI/ADI/SDI/SHL/SMI` | Immediate ALU (`SDI`: `imm-D`, `SMI`: `D-imm`) |

## 3. Assumption Ledger

| ID | Behavior & Rationale |
| --- | --- |
| A1 | **Bus interface:** Uses an unmultiplexed 16-bit `addr_o[15:0]` bus instead of the physical CDP1802 multiplexed `MA0..MA7` + `TPA`/`TPB` strobe pins; preserves architectural cycle semantics (`SC0..SC1`, `N0..N2`, `MRD#`, `MWR#`, `DMA`, `INT`). |
| A2 | **Instruction timing:** Synchronous FSM with 1 cycle per memory byte fetch/access (`S_FETCH`, `S_EXEC`, `S_MEM2`, `S_DMA`, `S_INT`), rather than the original 8-clock-per-machine-cycle (`S0`/`S1`/`S2`/`S3`) waveform. |
| A3 | **Opcode `68`:** Undefined on CDP1802 (later used as extended-instruction prefix on CDP1805/1806); implemented as a 1-byte NOP. |
| A4 | **Reset:** On `rst_n == 0` or RESET mode (`clear_n_i=0, wait_n_i=1`), clears `R[0]`, `X`, `P`, `Q`, `idle` and sets `IE=1`. `R[1..15]` and `D`/`DF`/`T` are also cleared on hard `rst_n == 0` for deterministic synthesis/simulation; soft RESET mode preserves `R[1..15]` per CDP1802 manual. |
| A5 | **Physical/Analog:** Static CMOS supply scaling, crystal oscillator, and pin electrical delays are out of scope. |
