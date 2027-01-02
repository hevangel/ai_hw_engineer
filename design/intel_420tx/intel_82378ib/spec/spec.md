# Intel 82378IB specification (modelled scope)

Section and table numbers are from the data book of March 1993
([bibliography](../../references.md)).

## Modelled

| Block | Module | Source |
|---|---|---|
| Configuration space: IDs, command (read only), status, 40h-42h, 44h-4Fh, 54h-57h, 80h-81h | `sio_cfg` | 4.1 |
| MEMCS#, one clock after each memory address phase (own DMA cycles included, A11): 0-512 KB, 512-640 KB, twelve 16 KB segments, F segment, extended memory with a hole | `sio_memdec` | 4.1.9-4.1.12, 4.1.21-4.1.23 |
| ISA/DMA memory cycles forwarded to PCI | `sio_memdec` | 4.1.13-4.1.16, Table 4-20 |
| BIOS ranges, aliases, positive or subtractive decode | `sio_memdec` | 4.1.18, 4.1.19 |
| RTC, keyboard, IDE, floppy, serial, parallel, port 92h, configuration RAM, BIOS timer and scatter/gather I/O ranges | `sio_iodec` | 4.1.19, 4.1.20, 4.1.24, 4.1.25, Table 5-19 |
| PCI arbiter: three two-input banks, fixed or rotating, CPU parking | `sio_arbiter` | 5.2, Tables 5-2, 5-3 |
| Request masking after a retry, RESUME#, master retry timer (41h bits 4-3) | `sio_arbiter` | 5.2.4 |
| Bus lock and resource lock (41h bit 1); the SIO as a locked target | `sio_arbiter`, `sio_pci_target` | 5.2.2.3, 5.2.6 |
| Arbiter off by the CPUREQ# strap (SIOREQ#, SIOGNT#, RESUME# pins); idle bus driven when parking is off | top | 5.2.5, 5.2.7 |
| ISA bus: refresh, DMA and PCI in rotation, CPU before DMA with an NMI pending; 4 us preemption of type A, B and F services | `sio_isa`, `intel_8237` | 5.4.5 |
| Encoded chip selects ECSADDR[2:0] and ECSEN#, RTCALE# two SYSCLKs | `sio_ecs` | 5.5.2.4, Tables 5-19, 5-28 |
| BIOS timer: SYSCLK / 8, stops at zero | `sio_bios_timer` | 4.3.4, 5.7.2 |

| PCI target: configuration, I/O, memory, interrupt acknowledge, subtractive sample point, target abort | `sio_pci_target` | 4.1.6, 5.1 |
| DMA controllers, low and high page registers | `sio_at` | 4.2 |
| Interrupt controllers, timer, ports 61h, 70h, 92h, F0h, IRQ12/M, coprocessor error, NMI | `sio_at` | 4.3-4.5, 5.7-5.9 |
| ISA cycles: SYSCLK, sizing and byte assembly, wait states, recovery, refresh | `sio_isa` | 4.1.17, 4.1.18, 5.3, 5.4.9 |
| Compatible timing: a hardware DREQ reaches the arbiter after eight SYSCLKs; software requests are not delayed | `sio_at`, `intel_8237` | 5.4.4.5 |
| Mask registers read back at 0Fh and DEh | `intel_8237` with `MASK_READ` | 4.2.6 |
| DMA cycles in compatible and type A, B, F timing, DACK#, TC, byte swap, ISA or PCI memory | `sio_isa` | 4.2.3, 5.3.5, 5.4, Table 5-6 |
| Extended mode registers (40Bh, 4D6h): 8-bit or shifted 16-bit device, timing, EOP as input; 32-bit address carry after a high page write; 16-bit device counted by bytes | `sio_at`, `intel_8237` | 4.2.3, 5.4.6 |
| Scatter/gather: command, status, table pointer and interrupt status registers (relocated by 57h), descriptor fetch, buffer reload, EOP or IRQ13 at the end | `sio_sg`, `sio_at` | 4.2.15-4.2.18, 5.4.10 |
| 8-byte DMA/ISA master line buffer, single transaction and 8-byte modes (40h bits 0, 1) | `sio_lbuf` | 5.6.1, 5.6.3 |
| PCI master posted write buffer, one dword (40h bit 2) | `sio_pwb` | 5.6.2 |
| ISA masters through a cascade channel: PCI memory, SIO registers (DMA, scatter/gather and BIOS timer included), SMEMR#/SMEMW#, byte swap to an 8-bit slave, REFRESH#, BIOSCS# | `sio_isamaster`, top | 5.3.3-5.3.5, 5.5.2.3, Table 5-7 |
| FLSHREQ# and, in guaranteed access time mode (41h bit 0), MEMREQ#; the bus waits for MEMACK#, and in that mode for the PCI bus, which is then held | top, `sio_arbiter`, `sio_isa` | 5.2.3 |
| PCI master for DMA memory and descriptors: retry, master and target abort | `sio_pci_master` | 5.1 |
| PAR, even parity one clock after driven AD | top | 5.1.5 |
| UBUSOE#, with floppy DMA enabled by the digital output register | top, `sio_at` | 3.8, 4.5.4 |

## Interface notes

ISA and PCI bidirectional pins appear as input, output and enable signals.
`sa[23:0]` carries both SA and LA. Command lengths: 8-bit 5 SYSCLKs after one
of BALE, 16-bit 2; ZEROWS# shortens them to 2 and 1. `master_oe` marks the
cycles the SIO drives on PCI.

`dma_addr` is high page, low page and the 8237 address (word channels shifted
by one). The ISA address decoder (48h-4Bh) decides whether it is on PCI.

While `isa_master` is high the SIO has released SA, SBHE# and the commands;
the master's signals come in on `sa_i`, `sbhe_n_i`, `memr_n_i` and so on.
`iochrdy_o` and `memcs16_o_n` are the SIO's drive of those shared lines.
`memack_n` may be tied low on a board with no posted write buffers to flush.
`lock_n_i` is LOCK#, and `refresh_n_i` is REFRESH# as an ISA master pulls it.
`bus_park_oe` asks the board to drive AD and C/BE# with the zeros on `ad_o`.
With the arbiter strapped off, `gnt0_n` is SIOREQ#, `gnt1_n` is RESUME# and
`req0_n` is SIOGNT#.

A scatter/gather channel is reloaded through the 8237's own registers while
DMA is off the bus; software's byte pointer flip-flop is put back.

## Comparison with 86Box

`scripts/run_oracle.sh` runs the same register accesses against the RTL and
86Box's `intel_sio.c`, `port_92.c` and `dma.c`. Every difference is listed,
with its reason, in [`oracle/expected_diffs.txt`](../oracle/expected_diffs.txt).
The 90h-9Fh alias of the page registers is in the data book (table 5-14) and
not in 86Box's IB.

## Not modelled

- The EOP pulse after a scatter/gather stop command.
- Scatter/gather tables in ISA memory (they are read over PCI).
- DSKCHG on SD7, the UBUSOE# cases that depend on it, and the power-up strap
  that says whether a floppy controller is on the utility bus.
- Encoded chip selects change with the command strobe; the chip decodes them
  from the address ahead of it.
- PCI parity checking is not part of the chip; SERR# is only an input.

The 82378IB has no PIRQ routing registers (58h-7Fh are reserved); later SIO
parts add them.

## Assumption ledger

Behaviour the data book does not state, or that the scan leaves unclear. None has been checked against silicon.

| # | Assumption | Reason |
|---|---|---|
| A1 | Revision ID reads 00h (parameter) | The default is printed as "xxh" |
| A2 | All three abort status bits are write-one-to-clear | Stated for bits 13 and 12, not bit 11 |
| A3 | MEMCS# extended memory runs from 1 MB to (47h + 1) x 2 MB - 1 | 4.1.12 also says 00h disables "the 2 MB-to-top region" |
| A4 | ISA/DMA addresses of 16 MB and above are forwarded to PCI | Every example in Table 4-20 does so; no rule is written |
| A5 | A rotating arbiter bank toggles whenever a grant through it is used, whichever input won | Table 5-3 only shows all requests active |
| A6 | The BIOS timer reads 0 after reset | The book calls it undefined at power-up |
| A7 | Configuration cycles to any function number answer | Single-function device; the field is not mentioned |
| A8 | In 32-bit mode the pages move in the clock the 8237 counts the transfer that wraps | Only the result is documented |
| A10 | A port 92h read returns the SIO's bits | The cycle runs on ISA too; which side drives is not stated |
| A11 | MEMCS# is asserted for the SIO's own master cycles too | 5.5 decodes it from the PCI address and excepts nothing; DMA reaches memory no other way |
| A9 | The three-way rotation runs refresh, DMA, PCI | The figure gives no order |
| A12 | A refresh cycle lasts four SYSCLKs | Read from a waveform figure that the scan does not preserve |
| A13 | A DMA cycle's destination strobe starts at the third command SYSCLK | As above |
| A14 | A descriptor's second dword holds the count register value (transfers less one) in bits 15-0 and end-of-list in bit 31; that last buffer is transferred | The book says the fields are loaded into the base registers |
| A15 | A scatter/gather IRQ13 stands until the channel gets a start or stop command | No clearing rule was found |
| A16 | An ISA master's commands and address are synchronous to PCICLK | The model has one clock |
| A17 | In single transaction mode a DMA or master read fetches only the dword asked for and keeps nothing | "One transaction" is not defined further |
| A18 | MASTER# counts only while a DMA channel holds the bus | How the pin is qualified is not stated |
| A19 | Line buffer read data is dropped on any PCI memory or I/O write to the SIO or ISA bus it accepts | 5.6.3.2 says when the SIO accepts such a write |
| A20 | A master holding LOCK# has highest priority with resource lock too | 5.2.2.3 says so without naming a mode; 5.2.6 lets a higher priority master intervene |
| A21 | The bus waits 64 PCICLKs for a retried PCI master that is ahead of DMA in the rotation | How the ISA arbiter sees a retried master is not stated |
| A22 | Counting down by bytes, the address is taken as even | Only the odd start counting up is described |
| A23 | The eight SYSCLKs apply by the programmed timing, cascade channels included; a DREQ withdrawn is forgotten at once and the next one waits again | 5.4.4.5 names compatible timing channels and describes only the assertion |

Cases where the scan is hard to read, taken as follows: the LPT2 range is
378h-37Fh, and configuration RAM is 800h-8FFh (Table 5-19 gives the bits).
