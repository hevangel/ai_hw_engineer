# Intel 420TX (Saturn, 82420 PCIset)

Intel's first PCI chipset, for Intel486 systems, announced in late 1992. Issue
[#624](https://github.com/hevangel/ai_hw_engineer/issues/624).

| Chip | Function | Status |
|---|---|---|
| [82378IB](intel_82378ib/README.md) (SIO) | PCI-to-ISA bridge | PCI and ISA bus with ISA masters and data buffers, scatter/gather DMA, interrupt and timer blocks |
| [82424TX](intel_82424tx/README.md) (CDC) | Cache and DRAM controller | Processor bus, registers, memory decode, DRAM and L2 cache controllers, PCI master and target, posting and bursts, reconstructed without its data sheet |
| [82423TX](intel_82423tx/README.md) (DPU) | Data path unit | Data paths, posting buffers and parity under an assumed control protocol; carries all of the chip set's data beside the 82424TX |

[`intel_420tx_host`](src/intel_420tx_host.sv) joins the 82424TX and 82423TX
as one host bridge; boards use it. All data passes through the 82423TX, with the
cache's data SRAMs on the processor's data bus; the 82424TX keeps addresses and
control, and drives only its own registers and messages.

## The documentation gap

The data sheets of the 82424TX and 82423TX were not located, only Intel's
two-page summaries ([bibliography](references.md)). The 82424TX is being
reconstructed from a sibling chip's data sheet, FreeBSD and 86Box, which is
weaker evidence; its [specification](intel_82424tx/spec/spec.md) tags each
register with its source. For the 82423TX the summary gives the pins and
features; how the 82424TX drives them is
[assumed](intel_82423tx/spec/spec.md#assumed-protocol).
