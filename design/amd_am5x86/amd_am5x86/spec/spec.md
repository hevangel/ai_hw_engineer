# AMD Am5x86 (AMD-X5-133) contract

Primary sources, with the short names used below and in the RTL:

- **DS**: AMD, *Am5x86 Microprocessor Family* data sheet, publication 19751
  Rev. C, March 1996.
  [PDF](https://www.amd.com/content/dam/amd/en/documents/archived-tech-docs/datasheets/19751.pdf)
- **BG**: AMD, *BIOS Development Guide*, publication 19720 Rev. C, August 1995.
  [PDF](https://www.amd.com/content/dam/amd/en/documents/archived-tech-docs/application-notes/19720.pdf)

## Chip boundary and names

One die is one chip here. The ordering codes differ only in package, supply
and case temperature, which RTL does not express.

| Ordering code | Package | Supply | Case |
| --- | --- | --- | --- |
| AMD-X5-133ADW | 168-pin PGA | 3.45 V | 55 °C |
| AMD-X5-133ADZ | 168-pin PGA | 3.45 V | 85 °C |
| AMD-X5-133SFZ | 208-pin SQFP | 3.3 V | 85 °C |
| AMD-X5-133SDZ | 208-pin SQFP | 3.45 V | 85 °C |

"Am5x86-P75" is a performance rating, not a different part. The Am5x86 is not
the Cyrix 5x86. The Am486DX4 and the Enhanced Am486 are separate chips.

## What is new compared with the original 486

| Feature | Original 486 / Am486DX | Am5x86, as implemented |
| --- | --- | --- |
| Internal clock | 1x | 4x CLK, or 3x with CLKMUL high (DS 9.3). Core, x87 and cache run on the multiplied clock; pins change on CLK edges |
| Cache | 8 KB, 4-way, write-through | 16 KB, 4-way, 256 sets, 16-byte lines (DS 4.6) |
| Write policy | Write-through | Write-back with four MESI states, or write-through, from WB/WT# at RESET (DS 4.4, 4.5) |
| Coherence | Invalidate on EADS# | Snoop with INV and HITM#; modified lines written back under HOLD, AHOLD or BOFF#; cycle reordering (DS 4.8) |
| Burst write | None | Four-doubleword copy-back and write-back with CACHE# (DS 4.8.8) |
| System management | None | SMI#, SMIACT#, RSM, SMRAM state image, I/O and HALT restart, SMBASE relocation (DS 7) |
| Clock control | None | STPCLK# and the Stop Grant cycle, also from HALT (DS 5) |
| Soft reset | None | SRESET keeps cache, CR0.CD/NW, SMBASE and x87 state (DS 6) |
| Identification | DX at reset | DX and CPUID "AuthenticAMD", EFLAGS.ID; family 4, model Eh/Fh at 4x (DS 10) |
| FLUSH#, WBINVD, INVD | Invalidate | Copy back first, then the documented special and acknowledge cycles (DS 4.9) |
| Cache test registers | 128 sets | 256 sets, EXT and Set State fields (DS 8) |

## Identification

| Mode | DX after reset and CPUID(1).EAX |
| --- | --- |
| 4x, write-through | 04Exh |
| 4x, write-back | 04Fxh |
| 3x, write-through | 048xh |
| 3x, write-back | 049xh |

x is the `STEPPING` parameter (A3).

## Pins

`amd_am5x86` has the data-sheet pins in lower case with `_n` for active low.
Bidirectional pins are split into input, output and enable. `rst_n` is the
inverse of RESET. `core_clk` is not a pin (A1). Outputs float when UP# or
FLUSH# is low in the last clock of RESET.

## Assumption ledger

| No. | Behaviour | Basis |
| --- | --- | --- |
| A1 | The PLL is outside the RTL. It supplies `core_clk` at 4x or 3x with edges aligned to CLK. Requests are registered at CLK edges before the core sees them | DS gives no PLL or synchronizer detail |
| A2 | x87 operands move over two internal pseudo-ports that never reach the bus | Shared 386/486 core |
| A3 | Stepping digit 4 by default | DS shows `x`; 86Box uses 0 for these models. A parameter |
| A4 | SMM revision identifier 00030000h | DS Table 13. BG Table 8-5 prints 20030000h; the two AMD documents conflict and the later data sheet is used |
| A5 | SMI# and STPCLK# wait one instruction after STI, MOV SS and POP SS | Same rule as INTR and NMI; DS is silent |
| A6 | SMI# is not serviced in shutdown; NMI, RESET and SRESET leave it | DS lists only NMI and reset |
| A7 | Reserved SMRAM doublewords FF28h, FF2Ch and FF08h-FF10h hold pending debug traps, CPL and I/O restart values | DS leaves their content undefined |
| A8 | RSM enters shutdown for a misaligned SMBASE, PG without PE, or NW without CD, and SMIACT# goes high | DS 7.5 lists the checks; the SMIACT# level is not stated |
| A9 | SRESET during SMM restarts at the reset vector with SMM still active: SMIACT# stays low until RSM or RESET | DS only says not to use SRESET to leave SMM |
| A10 | Flush acknowledge cycles have A2 high | Reading of DS Tables 7 and 8 |
| A11 | If an SMI# waited for RSM, SMIACT# is high for one CLK between the two entries | DS is silent; keeps external SMRAM decoding defined |
| A12 | TR4 LRU bit order: bit 7 selects the pair, bits 8 and 9 the way in pair 0 and 1 | DS gives only the field position |
| A13 | LOCK# stays low while a snoop write-back interrupts a locked sequence, and lasts until the CLK edge after the last cycle | DS 4.10.1 |
| A14 | PCD and PWT are low in line writes | DS is silent |
| A15 | INVD discards the array after its bus cycle completes | DS 4.9 does not order the two |

## Not modelled

- Clock-accurate instruction timing. The shared core takes its own number of
  clocks per instruction and has no pipeline or prefetch queue on this chip.
- The four 486 write buffers: a store waits for its bus cycle.
- JTAG. DS names the pins but gives neither the boundary-register order nor
  an identification code, so a TAP would be invented.
- BIST, and the PLL lock and Stop Clock timing (DS allows 10 to 20 clocks to
  leave Stop Grant; this model leaves at once).
- Voltage, temperature, drive strength and AC timing.

No equivalence with AMD silicon is claimed.
