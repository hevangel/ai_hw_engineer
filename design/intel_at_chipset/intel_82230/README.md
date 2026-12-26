# Intel 82230 AT-Compatible Support Chip

The **Intel 82230** is the control-plane half of the Intel 82230/82231 AT-compatible chipset, integrating 82284/82288 clock/ready/bus control, dual cascaded 8259A interrupt controllers, RTC/CMOS RAM decode with NMI masking, and 80287 coprocessor `ERROR#` / `IRQ13` latch control.

- **First-introduced / documentation bound:** By August 1988* (Intel *240017-002*, *1989 Intel Microprocessor and Peripheral Handbook Vol. 1*, p. 4-667 / PDF p. 1185; exact first-shipment date unconfirmed).
- **Tracking issue:** `hevangel/ai_engineer#298` (parent: `hevangel/ai_engineer#203`).
- **Why it matters:** Collapsed dozens of discrete TTL packages and standard LSI peripherals on IBM PC AT-compatible motherboards into a single control-plane device paired with the 82231.

## Documents

- Specification: [spec/spec.md](spec/spec.md)
- RTL: [src/intel_82230.sv](src/intel_82230.sv) (reuses [intel_8259.sv](../../intel_8259/src/intel_8259.sv))
- Formal: [formal/intel_82230.sby](formal/intel_82230.sby), [formal/intel_82230_props.sv](formal/intel_82230_props.sv)
- Integration testbench: [../tb/tb_at_chipset.cpp](../tb/tb_at_chipset.cpp)
- Final report: [report/final_report.md](report/final_report.md)
