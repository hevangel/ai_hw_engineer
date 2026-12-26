# Formal plan

| Target | Properties |
|---|---|
| `sio_arbiter` | At most one grant; a new grant goes to a requester or parks on the CPU; no move on an idle bus without a clock between; a lone requester is served; every grant reachable |
| `sio_bios_timer` | Counts down by one only, stays at zero, loads the written value |
| `sio_pci_target` | TRDY# only with DEVSEL#; read data only driven for reads and held until taken; abort only after a claim; expansion bus request held unchanged until acknowledged |
| `sio_isa` | One memory and one I/O command at most, both only under DMA; bus grant never taken back and not given inside a PCI cycle; refresh drives no I/O command; master request held until done |
| `sio_pci_master` | One data phase; no data driven on reads; starts only when granted and idle; master abort on time |

`sio_pci_master` assumes a target that keeps DEVSEL# until the cycle ends.

The decoders are combinational and covered by simulation.
