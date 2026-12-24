# AMD-645 peripheral bus controller specification

Source: data sheet 21095B.

## Interfaces

`amd645_top` is the core: a configuration port (one dword per request,
function number), a byte-wide I/O port, interrupt and DMA pins, two IDE
channels, keyboard and mouse byte links, a USB device port, a memory port for
the bus masters and power management inputs. [`amd645_pci`](../src/amd645_pci.sv)
puts PCI pins around it: type 0 configuration and subtractive I/O decode as a
target, ROM reads (ROMCS#), and one initiator for IDE, USB and ISA DMA.

## Function

| Unit | Module | Behaviour |
|---|---|---|
| Configuration | `amd645_cfg` | Functions 0 (ISA), 1 (IDE), 2 (USB), 3 (power management); 48h hides 1 and 2 |
| Interrupts | two `intel_8259`, `amd645_irq_route` | PC/AT cascade, PIRQA-D# and MIRQ0-2 steering by 55h-58h, ELCR at 4D0h/4D1h |
| Timers, RTC | `intel_8253_8254`, `motorola_mc146818` | 40h-43h; 70h-71h with NMI mask |
| DMA | two `intel_8237` | AT cascade, page registers 80h-8Fh |
| System ports | top | 61h, 92h (A20, fast reset gated by 41h bit 5), chip selects for 60h/64h and IDE task files |
| Keyboard and mouse | `amd645_kbc` | 82C42-compatible commands of table 7-1, set 2 to set 1 translation, IRQ1/IRQ12, A20 and reset |
| ROM | `amd645_pci_target` | Memory reads of FFFF0000h, F0000h and the ranges of function 0 offset 43h |
| IDE bus master | `amd645_ide_bm` | Command, status and PRD registers, PRD walk, 16-bit multiword or Ultra DMA transfers on two channels |
| Ultra DMA | `amd645_ide_bm`, `amd645_udma_crc` | Both strobe edges, pause and early termination, CRC on DD; enabled per drive by 50h-53h or SET FEATURES |
| USB | `amd645_usb_regs`, `amd645_uhci` | UHCI registers, frame list, queue head and TD walk, data through bus mastering; transaction-level device port |
| Power | `amd645_pm` | PM1 status/enable/control, 24/32-bit PM timer, general-purpose events, SCI or SMI, sleep request |

## Assumption ledger

| Id | Assumption | Why |
|---|---|---|
| B2 | 59h resets to 04h | Register description default |
| B3 | The USB I/O base reads 0301h after reset | The register diagram shows CC01h |
| B9 | Ultra DMA CRC is x^16+x^12+x^5+1 seeded 4ABAh | From ATA; the data sheet only names the CRC |
| B10 | A routed interrupt is presented active high while its PCI line is low | Sense at the 8259 input is not documented |
| B11 | Keyboard controller commands finish in one clock; A1h/AFh return 00h, C0h returns 03h | The data sheet gives no values or timing |
| B12 | USB bit times are not budgeted and host system error is never raised | Serial signalling is not modelled |
| B13 | The keyboard controller's A20 output is high after reset | 8042 port pins float high; the data sheet does not say |

## Data-sheet contradictions

- Function 3 class code: the register detail gives 0Ah = 03h and 0Bh = 0Ch,
  the summary 00h/00h; the model resets to 00h/00h and 61h-63h program it.
- IDE status reads 0280h in the table and 0200h in the bit detail; the model
  uses 0280h.

## PIRQ steering field order (data-sheet erratum)

The AMD bit diagrams do not match silicon. The VT82C586B data sheet (see the
bibliography) says these fields "were incorrectly documented in some earlier
revisions of this document. The silicon has not changed". The model uses the
corrected order, which 86Box also implements:

| Register | Bits 7-4 | Bits 3-0 |
|---|---|---|
| 55h | PIRQD# | MIRQ0 |
| 56h | PIRQA# | PIRQB# |
| 57h | PIRQC# | MIRQ1 |
| 58h | reserved | MIRQ2 |

That the AMD-645 behaves like the 586B here is an inference from the parts
being the same design; it was not checked on an AMD-645.

With 47h bit 5 set, the ELCR bits at 4D0h/4D1h put individual 8259 inputs in
level-triggered mode (`level_i` of [intel_8259](../../../intel_8259/)).

## Not modelled

ISA and XD bus timing; ISA memory cycles other than ROM reads; ROM writes;
the programmable PIO timing of function 1 4Ch (every cycle uses one fixed
strobe; the data registers take 16 bits, a dword as two cycles); Ultra DMA
analogue timing beyond the cycle-time field; the serial USB wire and its
bit stuffing and CRC; SMBus; distributed DMA and PC/PCI DMA; suspend states.
