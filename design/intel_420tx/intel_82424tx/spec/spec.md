# 82424TX core specification

## Sources

The 82424TX data sheet (Intel order 290467) was not found. What was used:

| Tag | Source | Strength |
|---|---|---|
| S | Intel, *Peripheral Components*, 1994 and 1995: two-page summary of the 82424TX/ZX | This chip, features only |
| L | Same books: full 82434LX (PCMC) data sheet, the Pentium sibling | Intel, another chip |
| F | FreeBSD 3.0 `sys/pci/pcisupport.c`, table `conf82424zx` (BSD licence) | This chip, a few bits |
| B | 86Box b9fb279 `src/chipset/intel_4x0.c` (GPL; read and run, not copied) | This chip, an emulator |

The 1995 book (order 296467-006) is at
`bitsavers.org/components/intel/_dataBooks/`, SHA-256
`a2cafaf60d7051f4549388095d77d5621b3062d3f06cf10e5936d18e6088240d`.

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
| 71h | Error status (no sources yet) | 00h | clear only | L |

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

## Assumptions

| ID | Assumption | Basis |
|---|---|---|
| A1 | CF8h, CF9h, CFAh and the configuration window behave as on the 82434LX | Same family; B uses mechanism #2 |
| A2 | Register fields not named by F behave as on the 82434LX or as B has them | No data sheet |
| A3 | SMRAM is A0000-BFFFFh: open admits any access, close sends data to PCI in SMM, lock clears open and freezes all but close; reset 00h | B; L's SMRS. B's reset value has bit 0 set |
| A4 | The 82424TX has no memory gap or frame buffer registers | No source shows them; B has 7C-7Fh |
| A5 | The DRAM row boundaries compare A[27:20] with A[31:28] zero | L, five rows; S says up to 160 MB |
| A6 | A new abort event wins over a clear in the same clock | Choice |

## Interface notes

`io_req` is a one-clock byte access; wider accesses must be split by the
caller. `cfg_fwd` and `cfg_ad` describe the PCI configuration cycle a later bus
interface will run. The memory decoder is combinational. `CPU_TYPE` and
`L2_STRAP` stand for the board straps.

## Not modelled

Host and PCI bus cycles, the PCI target and master, DRAM and cache control,
write posting, refresh, parity and error reporting, deturbo AHOLD, SMI and stop
grant cycles, the features the summary adds for the 82424ZX.
