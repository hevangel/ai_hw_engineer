# Intel 8051 / MCS-51 Specification

**First introduced: 1980** (Intel *MCS-51 Family of Single Chip Microcomputers Architectural Overview*, Order No. `210948`; *8051/8031/8052 User's Manual*).

## 1. Family Members in Scope

All members share the parameterized `intel_8051_core` RTL:

| Variant | On-Chip ROM | On-Chip RAM | Program Memory |
| --- | --- | --- | --- |
| **8051** | 4 KiB | 128 B | Internal or external (`EA=0`) |
| **8031** | None (ROM-less) | 128 B | External (`EXT_ROM=1`) |
| **8052** | 8 KiB | 256 B | Internal or external (`EXT_ROM=0`) |

## 2. SFR Map

| Addr | Name | Reset | Bit-Addr | Addr | Name | Reset | Bit-Addr |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `80h` | `P0` | `FFh` | Yes | `A0h` | `P2` | `FFh` | Yes |
| `81h` | `SP` | `07h` | No | `A8h` | `IE` | `00h` | Yes |
| `82h` | `DPL` | `00h` | No | `B0h` | `P3` | `FFh` | Yes |
| `83h` | `DPH` | `00h` | No | `B8h` | `IP` | `00h` | Yes |
| `87h` | `PCON` | `00h` | No | `C8h` | `T2CON` (8052) | `00h` | Yes |
| `88h` | `TCON` | `00h` | Yes | `CAh/CBh` | `RCAP2L/H` (8052) | `00h` | No |
| `89h` | `TMOD` | `00h` | No | `CCh/CDh` | `TL2/TH2` (8052) | `00h` | No |
| `8Ah/8Bh` | `TL0/TL1` | `00h` | No | `D0h` | `PSW` | `00h` | Yes |
| `8Ch/8Dh` | `TH0/TH1` | `00h` | No | `E0h` | `ACC` | `00h` | Yes |
| `90h` | `P1` | `FFh` | Yes | `F0h` | `B` | `00h` | Yes |
| `98h` | `SCON` | `00h` | Yes | `99h` | `SBUF` | `00h` | No |

## 3. Boolean Processor

- Bit addresses `00h..7Fh` map to internal RAM bytes `20h..2Fh`, bit `bit_addr[2:0]`.
- Bit addresses `80h..FFh` map to SFR byte `bit_addr & F8h`, bit `bit_addr[2:0]`.
- Supports `CLR`/`SETB`/`CPL` (`C` and `bit`), `MOV C, bit` / `MOV bit, C`, `ANL C, bit`/`/bit`, `ORL C, bit`/`/bit`, `JB`, `JNB`, `JBC`.

## 4. Interrupt Vectors & Priority

| Vector | Source | Enable (`IE`) | Flag |
| --- | --- | --- | --- |
| `0003h` | `INT0#` | `IE.0` (`EX0`) | `TCON.1` (`IE0`) |
| `000Bh` | Timer 0 | `IE.1` (`ET0`) | `TCON.5` (`TF0`) |
| `0013h` | `INT1#` | `IE.2` (`EX1`) | `TCON.3` (`IE1`) |
| `001Bh` | Timer 1 | `IE.3` (`ET1`) | `TCON.7` (`TF1`) |
| `0023h` | UART | `IE.4` (`ES`) | `SCON.1` (`TI`) \| `SCON.0` (`RI`) |

Global enable: `IE.7` (`EA`). High-priority group controlled by `IP[4:0]`. Fixed tie-breaking within each priority level: `INT0 > TF0 > INT1 > TF1 > UART`.

## 5. Assumption Ledger

| ID | Choice & Rationale |
| --- | --- |
| A1 | **Timing:** Single instruction per `clk_en` when reading internal or fast external program memory; abstracts the 12-oscillator machine-cycle timing into a clean synchronous Harvard interface. |
| A2 | **UART model:** Writing `SBUF` latches `tx_data_o`, pulses `tx_valid_o`, and sets `SCON.1 (TI)`; asserting `rx_valid_i` loads `SBUF` and sets `SCON.0 (RI)` so full-duplex serial protocols and monitors can run deterministically. |
| A3 | **8052 Timer 2:** `T2CON`, `RCAP2L/H`, `TL2/TH2` SFRs are present and writable/readable; full auto-reload/capture waveform modes beyond core register semantics are noted as future extension. |
| A4 | **Real software target:** Issue `#475` mentions BASIC-52 and PAULMON-style monitors; this baseline verifies the CPU, Boolean ALU, SFR map, Timers 0/1, UART, interrupts, and external `8031` program/data buses via a comprehensive MCS-51 verification harness, formal proofs, lint, and synthesis. |
| A5 | **Physical validation:** Digital RTL only; analog oscillator and electrical timing are out of scope. |
