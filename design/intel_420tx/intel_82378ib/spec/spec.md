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
| BIOS timer: SYSCLK / 8, stops at zero | `sio_bios_timer` | 4.3.4, 5.7.2 |

| PCI target: configuration, I/O, memory, interrupt acknowledge, subtractive sample point, target abort | `sio_pci_target` | 4.1.6, 5.1 |
| DMA controllers, low and high page registers | `sio_at` | 4.2 |
| Interrupt controllers, timer, ports 61h, 70h, 92h, F0h, IRQ12/M, coprocessor error, NMI | `sio_at` | 4.3-4.5, 5.7-5.9 |
| ISA cycles: SYSCLK, sizing and byte assembly, wait states, recovery, refresh | `sio_isa` | 4.1.17, 4.1.18, 5.3, 5.4.9 |
| Mask registers read back at 0Fh and DEh | `intel_8237` with `MASK_READ` | 4.2.6 |
| DMA cycles in compatible timing (8 SYSCLKs), DACK#, TC, byte swap, ISA or PCI memory | `sio_isa` | 5.3.5, 5.4, Table 5-6 |
| PCI master for DMA memory: retry, master and target abort | `sio_pci_master` | 5.1 |

## Interface notes

ISA and PCI bidirectional pins appear as input, output and enable signals.
`sa[23:0]` carries both SA and LA. Command lengths: 8-bit 5 SYSCLKs after one
of BALE, 16-bit 2; ZEROWS# shortens them to 2 and 1. `master_oe` marks the
cycles the SIO drives on PCI.

`dma_addr` is high page, low page and the 8237 address (word channels shifted
by one). The ISA address decoder (48h-4Bh) decides whether it is on PCI.

## Comparison with 86Box

`scripts/run_oracle.sh` runs the same register accesses against the RTL and
86Box's `intel_sio.c`, `port_92.c` and `dma.c`. Every difference is listed,
with its reason, in [`oracle/expected_diffs.txt`](../oracle/expected_diffs.txt).
The 90h-9Fh alias of the page registers is in the data book (table 5-14) and
not in 86Box's IB.

## Not modelled

PCI parity, posted write and line buffers (so every DMA transfer is one PCI
cycle), ISA masters (MASTER#, and so ISA-side access to internal registers),
scatter/gather and the extended DMA modes (their registers are claimed, read
zero and ignore writes), type A, B and F DMA timing, the DREQ-to-DACK# delay of
compatible timing, the 32-bit address carry of extended DMA, the floppy digital
output register's UBUSOE# effect, the encoded chip selects, the master retry
timer and bus or resource lock (41h), guaranteed access time with MEMREQ#/
FLSHREQ#/MEMACK#. A DMA block transfer holds off refresh until it ends.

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
| A8 | A DMA address is the pages concatenated with the 8237 address | Extended mode's 32-bit increment is not modelled |
| A10 | A port 92h read returns the SIO's bits | The cycle runs on ISA too; which side drives is not stated |
| A11 | MEMCS# is asserted for the SIO's own master cycles too | 5.5 decodes it from the PCI address and excepts nothing; DMA reaches memory no other way |
| A11 | The ISA bus goes to refresh, then DMA, then PCI | The book's three-way rotation is not modelled |
| A12 | A refresh cycle lasts four SYSCLKs | Read from a waveform figure that the scan does not preserve |
| A13 | A DMA cycle's destination strobe starts at the third command SYSCLK | As above |

Cases where the scan is hard to read, taken as follows: the LPT2 range is
378h-37Fh, and configuration RAM is 800h-8FFh (Table 5-19 gives the bits).
