# Bibliography

Documents are not committed (AMD copyright). SHA-256 values identify the
copies used.

| Document | Number, date | Pages | SHA-256 |
|---|---|---:|---|
| [AMD-640 System Controller Data Sheet](https://datasheets.chipdb.org/AMD/Other/21090C.pdf) (preliminary) | 21090C/0, June 1997 | 159 | `cbbe511e231ad1e84cc286c070d629a77498c498ac4774fb9899c49ecdc1a575` |
| [AMD-645 Peripheral Bus Controller Data Sheet](https://datasheets.chipdb.org/AMD/Other/21095B.pdf) (preliminary) | 21095B, June 1997 | 242 | `debfb04cce7821d7c50a5f5da30bd11791edaa785cb7d7a718704e1040172d55` |
| [AMD-640 Chipset BIOS Design Application Note](https://datasheets.chipdb.org/AMD/Other/21338A.pdf) | 21338A, March 1997 | 26 | `211c8f59175bad181db325861c2bed190d90109f40392173426278c92b70fa87` |
| [AMD-640 Chipset I/O Model Application Note](https://datasheets.chipdb.org/AMD/Other/21340A.pdf) (electrical models, not used by the RTL) | 21340A | 12 | `eb43f010a3c7813fbf8afa819f8a9f98d480ceeea6f9b2e014798a0b2079f708` |

Related VIA documentation:

- [VT82C595 (Apollo VP2 north bridge) data sheet](https://theretroweb.com/chip/documentation/vt82c595-630fa958ee258905873514.pdf)
- [VT82C586B (south bridge) data sheet](https://theretroweb.com/chip/documentation/586b-663cbc8bc3169191692915.pdf),
  SHA-256 `2d1eb6757029a179c6e092164d7d6c66ac6b5b1622e85f9569cc5ecd393e0a02`;
  source of the corrected PIRQ steering fields

Behaviour that neither AMD document states:

- UHCI register behaviour follows the Universal Host Controller Interface
  design guide, revision 1.1 (Intel), as named by the AMD-645 data sheet.
- The Ultra DMA CRC polynomial and seed follow the ATA/ATAPI specification.

Third-party reference: [86Box](https://github.com/86Box/86Box), submodule
`external/86box/86Box` at commit `b9fb2790fee6c3bd070a25085a0b4b15fa005507`,
files `src/chipset/via_apollo.c` and `src/chipset/via_pipc.c` (GPL; compiled
and run as a separate program, nothing copied into this design).
