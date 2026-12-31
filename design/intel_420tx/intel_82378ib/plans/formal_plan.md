# Formal plan

| Target | Properties |
|---|---|
| `sio_arbiter` | At most one grant; a new grant goes to a requester or parks on the CPU; no move on an idle bus without a clock between; a lone requester is served; every grant reachable |
| `sio_bios_timer` | Counts down by one only, stays at zero, loads the written value |
| `sio_pci_target` | TRDY# only with DEVSEL#; read data only driven for reads and held until taken; abort only after a claim; expansion bus request held unchanged until acknowledged |
| `sio_isa` | One memory and one I/O command at most, both only under DMA; bus grant never taken back and not given inside a PCI cycle; refresh drives no I/O command; master request held until done |
| `sio_sg` | DMA held off while work is pending; loads and fetches start only with DMA and the PCI target off the bus and are held until answered; channel 4 never active |
| `sio_lbuf` | PCI cycles held unchanged; only dirty data written, never with empty byte enables; done only for a request |
| `sio_pwb` | Every enabled byte written to ISA exactly once, unchanged; request held until acknowledged |
| `sio_isamaster` | Drives nothing without a master; a forwarded cycle ends only once served; one register access a command |
| `sio_ecs` | Idle code with no decode; RTCALE# only for index port writes; BIOSCS# only for BIOS |
| `sio_pci_master` | One data phase; no data driven on reads; starts only when granted and idle; master abort on time |

`sio_pci_master` assumes a target that keeps DEVSEL# until the cycle ends.

The decoders are combinational and covered by simulation.
