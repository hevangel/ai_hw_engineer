# Intel 82378IB specification (modelled scope)

Section and table numbers are from the data book of March 1993
([bibliography](../../references.md)).

## Modelled

| Block | Module | Source |
|---|---|---|
| Configuration space: IDs, command (read only), status, 40h-42h, 44h-4Fh, 54h-57h, 80h-81h | `sio_cfg` | 4.1 |
| MEMCS# for PCI masters: 0-512 KB, 512-640 KB, twelve 16 KB segments, F segment, extended memory with a hole | `sio_memdec` | 4.1.9-4.1.12, 4.1.21-4.1.23 |
| ISA/DMA memory cycles forwarded to PCI | `sio_memdec` | 4.1.13-4.1.16, Table 4-20 |
| BIOS ranges, aliases, positive or subtractive decode | `sio_memdec` | 4.1.18, 4.1.19 |
| RTC, keyboard, IDE, floppy, serial, parallel, port 92h, configuration RAM, BIOS timer and scatter/gather I/O ranges | `sio_iodec` | 4.1.19, 4.1.20, 4.1.24, 4.1.25, Table 5-19 |
| PCI arbiter: three two-input banks, fixed or rotating, CPU parking | `sio_arbiter` | 5.2, Tables 5-2, 5-3 |
| BIOS timer: SYSCLK / 8, stops at zero | `sio_bios_timer` | 4.3.4, 5.7.2 |

## Interface notes

`MEMCS#`, `GNT#` and `REQ#` are active high in the model. The arbiter's inputs
are, from bit 0: the SIO itself, REQ0#, CPUREQ#, REQ1#.

## Not modelled

The PCI target and master, the ISA bus and its timing, interrupt acknowledge,
posted write and line buffers, DMA (including scatter/gather, extended modes
and page registers), timers, interrupt controllers, ports 61h, 70h, 92h and F0h,
NMI logic, the master retry timer and bus or resource lock (41h), guaranteed
access time with MEMREQ#/FLSHREQ#/MEMACK#, and the encoded chip select values.

The 82378IB has no PIRQ routing registers (58h-7Fh are reserved); later SIO
parts add them.

## Assumption ledger

Behaviour the data book does not state. None has been checked against silicon.

| # | Assumption | Reason |
|---|---|---|
| A1 | Revision ID reads 00h (parameter) | The default is printed as "xxh" |
| A2 | All three abort status bits are write-one-to-clear | Stated for bits 13 and 12, not bit 11 |
| A3 | MEMCS# extended memory runs from 1 MB to (47h + 1) x 2 MB - 1 | 4.1.12 also says 00h disables "the 2 MB-to-top region" |
| A4 | ISA/DMA addresses of 16 MB and above are forwarded to PCI | Every example in Table 4-20 does so; no rule is written |
| A5 | A rotating arbiter bank toggles whenever a grant through it is used, whichever input won | Table 5-3 only shows all requests active |
| A6 | The BIOS timer reads 0 after reset | The book calls it undefined at power-up |

Cases where the scan is hard to read, taken as follows: the LPT2 range is
378h-37Fh, and configuration RAM is 800h-8FFh (Table 5-19 gives the bits).
