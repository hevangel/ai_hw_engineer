# Intel 82231 AT-Compatible Support Chip

The **Intel 82231** is the timing/DMA/refresh half of the Intel 82230/82231 AT-compatible chipset, integrating a three-channel 8254 programmable interval timer, dual cascaded 8237A DMA controllers (8-bit master and 16-bit slave), AT DMA page registers (`80h–8Fh`), and System Control Port B (`61h`) speaker-gate and DRAM refresh-toggle logic.

- **First-introduced / documentation bound:** By August 1988* (Intel *240017-002*, *1989 Intel Microprocessor and Peripheral Handbook Vol. 1*, p. 4-667 / PDF p. 1185; exact first-shipment date unconfirmed).
- **Tracking issue:** `hevangel/ai_engineer#299` (parent: `hevangel/ai_engineer#203`).
- **Why it matters:** Consolidated AT-compatible timing, cascaded 8/16-bit DMA, memory paging, and refresh arbitration logic into one package paired with the 82230.

## Documents

- Specification: [spec/spec.md](spec/spec.md)
- RTL: [src/intel_82231.sv](src/intel_82231.sv) (reuses [intel_8253_8254.sv](../../intel_8253_8254/src/intel_8253_8254.sv), [intel_8237.sv](../../intel_8237/src/intel_8237.sv))
- Formal: [formal/intel_82231.sby](formal/intel_82231.sby), [formal/intel_82231_props.sv](formal/intel_82231_props.sv)
- Integration testbench: [../tb/tb_at_chipset.cpp](../tb/tb_at_chipset.cpp)
- Final report: [report/final_report.md](report/final_report.md)
