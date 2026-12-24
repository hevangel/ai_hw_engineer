# Formal plan

| Target | Properties |
|---|---|
| `sio_arbiter` | At most one grant; a new grant goes to a requester or parks on the CPU; no move on an idle bus without a clock between; a lone requester is served; every grant reachable |
| `sio_bios_timer` | Counts down by one only, stays at zero, loads the written value |
| `sio_pci_target` | TRDY# only with DEVSEL#; read data only driven for reads and held until taken; abort only after a claim; expansion bus request held unchanged until acknowledged |

The decoders are combinational and covered by simulation.
