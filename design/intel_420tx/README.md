# Intel 420TX (Saturn, 82420 PCIset)

Intel's first PCI chipset, for Intel486 systems, announced in late 1992. Issue
[#624](https://github.com/hevangel/ai_hw_engineer/issues/624).

| Chip | Function | Status |
|---|---|---|
| [82378IB](intel_82378ib/README.md) (SIO) | PCI-to-ISA bridge | PCI and ISA bus, DMA, interrupt and timer blocks; no ISA masters, buffers or scatter/gather |
| 82424TX (CDC, [#625](https://github.com/hevangel/ai_hw_engineer/issues/625)) | Cache and DRAM controller | Not started |
| 82423TX (DPU, [#626](https://github.com/hevangel/ai_hw_engineer/issues/626)) | Data path unit | Not started |

## The documentation gap

Only Intel's two-page summaries of the 82424TX and 82423TX were located; their
register descriptions were not ([bibliography](references.md)). A model of
those two chips would have to take its register map from secondary sources
such as emulator code, which would be weaker evidence than a data sheet. They
are waiting for the data sheet or for a decision to accept that.
