# 82424TX core specification

## Sources

The 82424TX data sheet (Intel order 290467) was not found. What was used:

| Tag | Source | Strength |
|---|---|---|
| S | Intel, *Peripheral Components*, 1994 and 1995: two-page summary of the 82424TX/ZX | This chip, features only |
| L | Same books: full 82434LX (PCMC) data sheet, the Pentium sibling | Intel, another chip |
| F | FreeBSD 3.0 `sys/pci/pcisupport.c`, table `conf82424zx` (BSD licence) | This chip, a few bits |
| P | Intel, *Intel486 Microprocessors and Related Products*, 1995 (241731-002) | Intel, the processor's bus |
| B | 86Box b9fb279 `src/chipset/intel_4x0.c` (GPL; read and run, not copied) | This chip, an emulator |

The 1995 book (order 296467-006) is at
`bitsavers.org/components/intel/_dataBooks/`, SHA-256
`a2cafaf60d7051f4549388095d77d5621b3062d3f06cf10e5936d18e6088240d`; P is at
`bitsavers.org/components/intel/80486/`, SHA-256
`4448a42c26cdb559b941c0f3358b78ee43031929e7b7001f33109430aab5ee98`.

## I/O registers

| Port | Register | Behaviour | Tag |
|---|---|---|---|
| CF8h | Configuration Space Enable: key 7:4, function 3:1 | A non-zero key opens C000h-CFFFh | L; mechanism #2 also B |
| CF9h | Turbo-Reset Control: deturbo, hard reset enable, reset | A 0 to 1 write of bit 2 pulses hard reset or INIT | L, B |
| CFAh | Forward (bus number) | Non-zero makes type 1 cycles | L |

C0xxh reaches the CDC's registers; C100h-CFFFh is forwarded to PCI: A[11:8] is
the device, type 0 selects it with AD[16+n] (L, figures 6 and 7).

## Configuration registers

"Mask" is the writable bits.

| Offset | Register | Reset | Mask | Tag |
|---|---|---|---|---|
| 00-03h | Vendor 8086h, device 0483h | | 00 | B; ID also F |
| 04-05h | PCI command: bit 1 memory access, 6 parity, 8 SERR#; bit 2 reads 1 | 0006h | 0142h | L, B |
| 06-07h | PCI status: DEVSEL# medium; bits 12, 13 write 1 to clear | 0240h | 3000h clear | L, B |
| 08-0Bh | Revision 00h, class 060000h | | 00 | B |
| 0Dh | Latency timer | 20h | F0h | B |
| 50h | Host CPU: type 7:5 (strap), L1 enable 2, 33 MHz 0 | strap | 05h | F, L; B lets 7:5 be written |
| 51h | Deturbo frequency | 80h | C0h | L, B |
| 52h | L2 control: size 7:6 and present 5 (strap), 2-1-1-1 2, write-back 1, enable 0 | strap | 1Fh | F, B |
| 53h | Host posting control | 00h | 0Bh | B; bits 0, 1 F |
| 54h | PCI posting control | 00h | 07h | B; bits 0, 1 F |
| 55h | DRAM control: page mode 0, 1, 6; refresh off 2; timing 5 | 00h | FFh | F; mask unknown (B) |
| 56h | Parity: cache 5, DRAM 4 | 00h | FFh | F; mask unknown (B) |
| 57h | SMRAM: open 6, close 5, lock 4, enable 3 | 00h | 78h | B, layout like L's 72h |
| 58h | DRAM timing | 00h | 01h | B |
| 59-5Fh | Attribute map PAM0-6 | 0Fh, then 00h | 77h | L, B |
| 60-64h | DRAM row boundaries in MB, five rows | 02h | FFh | L; five rows from S and F |
| 70h | Error command | 00h | C7h | B |
| 71h | Error status: shutdown cycle seen, bit 0 (no other source yet) | 00h | clear only | L |

## Memory decode

- 0-512 KB: DRAM. A0000-BFFFFh: PCI, or SMRAM.
- 80000-9FFFFh and C0000-FFFFFh: the attribute map sends reads and writes to
  DRAM separately; 16 KB pieces from C0000h, one 64 KB piece at F0000h (L,
  table 4; B).
- From 1 MB: DRAM below the last row boundary, otherwise PCI. A row holds the
  addresses whose A[27:20] is below its boundary and not below the previous
  one (L, 3.2.20).
- Cacheable (KEN#): L1 enabled and DRAM. A write-protected piece is cached for
  code reads only; SMRAM never (L).

## Processor bus

| Cycle | Handling | Tag |
|---|---|---|
| Every transfer | Ended with BRDY#, so a line fill continues at the addresses the CPU drives; RDY# is not used | P 10.2 |
| Cacheable read | KEN# low before the first BRDY#; all four bytes returned | P 10.2.3 |
| Memory | DRAM port or PCI memory read/write, as decoded | L |
| I/O | Own registers, a configuration cycle, or PCI I/O | L |
| Interrupt acknowledge | First (address 4) ended locally, second (address 0) run on PCI | P 10.2.10; A8 |
| Shutdown | PCI special cycle 0000h, INIT, 71h bit 0 | L; A10 |
| Flush (BE# 1101, from INVD and WBINVD) | The second level cache is flushed, then BRDY# | P table 10-9; L |
| Halt, write back, stop grant | Ended locally | A7 |
| PCI master or target abort | Read data all ones; status bit set (not for a special cycle's master abort) | L |

`cdc_bridge` talks to the DRAM controller and the PCI master through ports that
hold a request, unchanged, until a one-clock done.

## PCI master

| Behaviour | Tag |
|---|---|
| REQ# until the address phase; start when GNT# and the bus is idle | L; A11 |
| One data phase, except the bursts of posted writes; FRAME# off as the last IRDY# goes on | A11; A20 |
| Master abort when no DEVSEL# by the fourth clock after the address | A11 |
| Target abort: STOP# with DEVSEL# gone | A11 |
| Retry (STOP# without TRDY#): run again, REQ# off in between | A11 |
| STOP# with TRDY# completes the transfer | A11 |
| PAR even over AD and C/BE#, one clock later, when driving AD | L; A11 |
| A granted idle master drives AD, C/BE# and PAR | A11 |

The CPU clock and PCICLK are one clock here. The data on AD is the 82423TX's;
this chip drives addresses, its own messages and PAR.

## DRAM controller

| Behaviour | Tag |
|---|---|
| Five rows, RAS[4:0]#; eight CAS[7:0]#; 2 to 160 MB of 70 ns fast page mode SIMMs | S |
| Two 32-bit banks interleaved on A2: CAS[3:0]# and CAS[7:4]# | S names interleave; A12 |
| Row address A24, A22, A20:A12; column A23, A21, A11:A3 | L table 12; A12 |
| Page mode by cycle type: 55h bit 0 writes, bit 1 code reads, bit 6 data reads | F |
| Refresh every 15.6 us (520 clocks at 33 MHz, 390 at 25 MHz by 50h bit 0) unless 55h bit 2 | L, F |
| 58h bit 0 adds a clock before CAS# | L (CAS wait state) |
| CAS before RAS, all rows at once, ahead of a waiting request | A13 |

Clocks from the request to done (A13): closed page 5, page hit 3, page miss 6;
one more with 58h bit 0, and more behind a refresh. CAS# is low for one clock.
S's `MA[10:1]`, `OMA0` and `EMA0` pins appear as one `ma[10:0]`.

## PCI target

Other masters reach main memory. Signals and sequence are those of the sibling
82434LX (L, 3.2.4 and its PCI slave signals) and the SIO data book (MEMCS#).

| Behaviour | Source |
|---|---|
| Claims memory commands 6, 7, Ch, Eh, Fh when MEMCS# is low one or two clocks after the address phase; DEVSEL# slow | L |
| Only with PCICMD bit 1 set, never the CDC's own cycles, only addresses the decoder sends to DRAM outside SMM (SMRAM only while open) | L (MAE); A14 |
| Reads burst to the end of the 16-byte line, and so do writes with 54h bit 0; a master that keeps FRAME# is disconnected with STOP# | L; A22 |
| Without posting a write goes to DRAM, the line is invalidated, then TRDY#; with it, TRDY# at once and both afterwards | L; A14, A22 |
| Invalidation: AHOLD; one clock later the address on A[31:4] with EADS# | P |
| AHOLD only between processor cycles or while one waits for PCI | A14 |
| Read data parity on PAR one clock later | L |
| The processor side and the target take turns at DRAM | A14 |

The processor's L1 is write through, so reads need no snoop.

## Posting and bursts

The three enables are L's; the depths and orders are this design's.

| Enable | Behaviour | Source |
|---|---|---|
| 53h bit 1, CPU to PCI posting | A processor memory write ends at once, into a four-dword buffer; other PCI and I/O cycles run after it drains | L; A20 |
| 54h bit 1, CPU to PCI bursts | Posted writes to consecutive dwords share one transaction | L; A20 |
| 0Dh, latency timer | A burst ends after MLT x 16 clocks once GNT# is gone | L |
| 53h bit 0, CPU to memory posting | A DRAM write ends at once, into a four-dword buffer | L; A21 |
| 53h bit 3, read around write | A read goes ahead of queued writes to other lines | L; A21 |
| 54h bit 0, PCI to memory posting | A master's burst fills one line buffer; DRAM is written and the line invalidated afterwards | L; A22 |

Ordering kept: a master reaches memory only after the processor's posted
writes; while its data is not in DRAM no new processor access to memory
starts; a processor PCI or I/O cycle does not end while a master's line is not
yet invalidated.

## Second level cache

`cdc_l2` is direct mapped with 16-byte lines, external data SRAM, a tag SRAM of
nine tag bits and a valid bit, and a dirty bit SRAM (TA[8:0], VALID, DIRTYD and
DIRTYQ of the chip's pin list, S). It sits in front of the memory posting buffer:
the processor's writes update the SRAMs as they arrive, and what goes on to DRAM
(written through, or evicted) queues in the buffer in order.

| 52h SCS | Size | Index | Tag | Cacheable |
|---|---|---|---|---|
| 00 | 64 KB | A[15:4] | A[24:16] | below 32 MB |
| 01 | 128 KB | A[16:4] | A[25:17] | below 64 MB |
| 10 | 256 KB | A[17:4] | A[26:18] | below 128 MB |
| 11 | 512 KB | A[18:4] | A[27:19] | below 256 MB |

| Behaviour | Source |
|---|---|
| 52h: size 7:6, present 5, 2-1-1-1 2, write-back 1, enable 0 | F, B |
| A line is allocated only on a processor line fill (KEN#); never for a PCI master | L (disabling KEN# stops fills); A17 |
| No allocation on a write miss | L |
| Write-through: a hit updates the cache and DRAM | L |
| Write-back: a processor hit updates the cache and sets dirty; a dirty line is written back before its entry is reused | L |
| A PCI master never takes data from or puts data into the SRAMs: a dirty line it hits is written back first, its write invalidates the line, and the access goes to DRAM | A18 |
| Flush special cycle: every line is read, dirty ones written back in write-back mode, all invalidated | L |
| SMRAM at A0000-BFFFFh is never cached | A19 |

The controller sits on the DRAM port that the processor and the PCI target
share, so it handles one access at a time and both see one memory. A flush takes
one port request at a time between lines.

Software must flush before it changes size or write policy or disables the
cache, as L requires. After reset the SRAMs hold anything: flush first, with the
cache disabled and write-through selected, which only invalidates.

## Assumptions

| ID | Assumption | Basis |
|---|---|---|
| A1 | CF8h, CF9h, CFAh and the configuration window behave as on the 82434LX | Same family; B uses mechanism #2 |
| A2 | Register fields not named by F behave as on the 82434LX or as B has them | No data sheet |
| A3 | SMRAM is A0000-BFFFFh: open admits any access, close sends data to PCI in SMM, lock clears open and freezes all but close; reset 00h | B; L's SMRS. B's reset value has bit 0 set |
| A4 | The 82424TX has no memory gap or frame buffer registers | No source shows them; B has 7C-7Fh |
| A5 | The DRAM row boundaries compare A[27:20] with A[31:28] zero | L, five rows; S says up to 160 MB |
| A6 | A new abort event wins over a clear in the same clock | Choice |
| A7 | Halt, flush, write back and stop grant cycles need no PCI cycle | L names only shutdown |
| A8 | One PCI interrupt acknowledge serves the processor's locked pair | PCI has one; P ignores the first cycle's data |
| A9 | CF8h, CF9h and CFAh answer only byte accesses; wider ones go to PCI | L calls them 8-bit; a dword write to CF8h is the mechanism #1 probe |
| A10 | 71h bit 0 and the shutdown behaviour are as on the 82434LX | No data sheet |
| A11 | PCI master rules follow PCI 2.0 as recalled; the specification text was not consulted | No copy used |
| A12 | A row is two interleaved banks of one SIMM size; non-interleaved rows are not supported | 5 rows of two 16 MB SIMMs give S's 160 MB; no register for the choice is known |
| A13 | The DRAM clock counts, refresh type and priority are this design's, not Intel's | No data sheet; checked against 70 ns part limits as recalled |
| A14 | The target's one-dword transfers, unposted writes, order of write and snoop, snoop windows, decode as outside SMM and turn taking are this design's | Simplest behaviour that keeps the bus rules |
| A15 | The 82378IB's MEMCS# is asserted for its own DMA cycles too | The data book decodes it from the PCI address and does not except them; DMA has no other way to memory |
| A16 | Nine tag bits for every size, one 32-bit data bank addressed by the CDC (the chip splits the address over a latch and bank selects) | S gives TA[8:0]; the latch and interleave wiring are not documented |
| A17 | A fill reads the whole line into the SRAM, then serves the processor from it | Own design; no early restart |
| A18 | PCI accesses look the line up, write it back if dirty, invalidate it on a write, and go to DRAM | No path from the SRAMs to AD through the 82423TX is assumed; what Intel's chip did is not documented |
| A19 | SMRAM is not cached; a flush walks whether or not the cache is enabled; bit 2 clear adds one clock to a lookup; the clock counts are not Intel's 2-1-1-1 | Own design |
| A20 | The CPU to PCI buffer is four dwords; only memory writes are posted; a burst needs rising consecutive addresses, and ends at STOP#; an abort of a posted write only sets the status bit | L names the buffer and the enables, not these details |
| A21 | The memory buffer is four dwords; read around write compares 16-byte lines; a master's access is never posted or read around, and waits for it to empty | Own design |
| A22 | One line of PCI write data is buffered and invalidated once; bursts stop at the line, and at once unless AD[1:0] is 00; 54h bit 0 is taken as it was at the address phase; bit 1 does not concern the target | L for the line boundary (STOP#); the rest own design |
| A23 | A processor write cycle drives HD and is backed off for a PCI master's write back; a read or a special cycle does not drive HD and is not | See Backing the processor off |

## Interface notes

`cpurst_req` and `init_req` are one-clock requests to the reset logic. The
memory decoder is combinational. `CPU_TYPE` and `L2_STRAP` stand for the board
straps. In `intel_82424tx_core`, `io_req` is a one-clock byte access.

## The 82423TX

This chip has no memory or cache data pins. The 82423TX holds all of it, under
its [assumed protocol](../../intel_82423tx/spec/spec.md#assumed-protocol):

| Data | Way |
|---|---|
| Processor write to DRAM, and a line written back | HD into the memory post buffer (HSTB#) as the write is queued or starts; to MD while MR/W# (the DRAM's WE#) is low; MSTB# removes it |
| DRAM read for the processor or a line fill | MSTB# takes MD; HSTB# drives it on HD, where the cache SRAMs take a fill |
| Processor to and from PCI | HD through the PCI post buffer and the read register (PSTB#, HSTB#). After an abort, PSTB# with IRDY# off drops the dead entry |
| PCI master to and from DRAM | AD through the two PCI-side buffers (PSTB#, MSTB#); a dword without a byte enabled is not kept |
| Cache SRAMs | On HD. They drive a hit, and hold it a clock for the processor's BRDY# |

Only one of these may use HD or HSTB# in a clock. While a line is written back
for a PCI master, no processor write data is taken and no read is finished,
and a processor request does not start in the clock a hit's data is held.
PCIDP is folded into PAR.

### Backing the processor off

A PCI master's access to a dirty line makes the SRAMs write the line back over
HD. A processor in a write cycle drives HD itself, so BOFF# takes it off the
bus: it floats its buses and, after BOFF# ends, runs the cycle again from ADS#.

- BOFF# is driven only while a line is written back for a PCI master and the
  processor has a write (memory or I/O) on the bus, including one whose ADS#
  comes during the write back. Reads go on waiting for BRDY#.
- The cache takes one clock before the SRAMs drive HD, for the processor to let
  go.
- From BOFF# to the ADS# that runs the cycle again there is no BRDY#, no
  register or DRAM access is started from HD, and the posting buffers take
  nothing from it. What was taken before BOFF# stands; the cycle is not done
  twice.

ASSUMPTION A23: special cycles leave HD floating (the repository's 486 model
does), so a flush that writes lines back needs no BOFF#. The one-clock lead and
the choice to back off only write cycles are this model's: the data sheet's
BOFF# timing was not found.

## Not modelled

Cache and DRAM parity, the L1 write-back mode (HITM#), burst SRAM timing, a PCI slave
DEVSEL# faster than slow, fast back-to-back, retry and target abort as a slave,
LOCK#, merging of byte writes, PCI read prefetch beyond one dword, parity checking
(PERR#, SERR#), 8 and 16-bit bus sizing, deturbo,
SMI and stop grant handshakes, the features the summary adds for the 82424ZX.
