# Cx486DX model specification

The complete Cyrix data book was not located. Sources: [Cyrix Cx486DX/DX2 data sheet, electrical chapter only](https://datasheet.octopart.com/CX486DX2-V66QP-Cyrix-datasheet-180483413.pdf); [Cyrix CPU detection guide](https://www.ardent-tool.com/CPU/docs/Cyrix/detect.pdf);
[TI486 SM-mode reference guide SRZU019A](http://www.ardent-tool.com/CPU/docs/TI/486dx2sm.pdf), a licensed part used as a secondary source.

## Model

- The [486 reference](../../../i486_reference/): 486 instruction set,
  integrated x87 and 8 KB unified cache, operated write-through.
- Configuration ports 22h/23h: CCR1 (C1h), CCR2 (C2h), CCR3 (C3h), SMAR
  (CDh–CFh), DIR0 (FEh, reads 1Ah) and DIR1 (FFh, parameter `STEPPING`).
  SMI_LOCK (CCR3 bit 0) freezes the SMM control bits until reset.

## Assumption ledger

| ID | Assumption | Validation |
| --- | --- | --- |
| D1 | Reset EDX is 0400h in DH with device identifier 1Ah in DL. | Pin program; open |
| D2 | CR0 resets to 60000010h. | Pin program; open |
| C1 | Only the next port 23h access is claimed after a port 22h write. | Pin program |
| C2 | Indexes other than CCR1–CCR3, SMAR and DIR are reserved: they read zero and ignore writes. | Pin program; open |
| D3 | Core instruction behaviour and reset state not listed above follow the Intel 486 reference. | Linux boot; open |

## Not modelled

Write-back cache mode (the WBAK control bit is stored but has no effect); SMM
entry, SMM memory and the SMI pins; HITM#, INVAL and the other write-back
pins; Cyrix's own pipeline, multiplier and FPU timings; clock, power and
package behaviour.
