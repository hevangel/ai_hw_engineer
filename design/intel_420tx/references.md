# Intel 420TX bibliography

Nothing below is stored in the repository.

| Source | Use | SHA-256 of the copy read |
|---|---|---|
| Intel, *82420 PCIset ISA and EISA Bridges*, March 1993, [Bitsavers](https://mirrorservice.org/sites/www.bitsavers.org/pdf/intel/PCI/82420_PCIset_ISA_and_EISA_Bridges_Mar93.pdf) | Full 82378IB SIO data sheet (text extracted with pdftotext) | `d7851567f97f4479337172f5318e61a915d4d10f9047d7fab346e0b9b86bb920` |
| Intel, *Peripheral Components*, 1994, [archive.org](https://archive.org/details/bitsavers_inteldataBeralComponents_92852698) | Two-page summaries of the 82423TX and 82424TX (features and block diagram) | `74225f832c31cd6c1e2580118f956970a5c2a90f76c563497682c98b4e70c5e9` |

Order number 290467, printed in the 82423 summary, looks like the full
82423/82424 data sheet. No copy was located on 2026-12-24.

Secondary, for dating: Michael Slater's [Microprocessor Report article](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/061602.pdf), December 1992, on the Comdex unveiling; and [OS/2 Museum on the 420TX](https://www.os2museum.com/wp/intel-420tx-chipset).

## Added for the 82424TX

- Intel, *Peripheral Components*, 1995 (296467-006), at
  `bitsavers.org/components/intel/_dataBooks/`: the 82424ZX/TX summary and the
  full 82434LX data sheet. SHA-256
  `a2cafaf60d7051f4549388095d77d5621b3062d3f06cf10e5936d18e6088240d`.
  The 1996 edition has no 82424.
- FreeBSD 3.0 `sys/pci/pcisupport.c` (cgit.freebsd.org), table `conf82424zx`.
- 86Box `src/chipset/intel_4x0.c`, commit b9fb279.
