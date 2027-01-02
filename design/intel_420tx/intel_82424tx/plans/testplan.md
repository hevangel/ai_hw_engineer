# Test plan

`tb/tb_main.cpp`: configuration window and PCI addresses, Turbo-Reset, every
register's reset and write masks, status clearing, SMRAM lock, row selection,
every attribute map segment and code, SMRAM access rules.

`tb/tb_host.cpp`: an Intel486 bus master against DRAM and PCI models with
random waits: line fills from each start address, routing by the attribute map
and SMRAM, I/O and configuration forwarding, wide accesses to the registers,
aborts, interrupt acknowledge and special cycles, and cache invalidations asked
for at every point of memory and I/O cycles and between two transfers, with the
CPU floating its address.

`tb/tb_target.cpp`: the PCI target against a master model: every memory command,
MEMCS# one or two clocks after FRAME#, late IRDY#, bursts to the line end with
posting on, off and changed mid-transaction, byte enables, what it tells the
chip about buffered data, and the cycles it must ignore.

`tb/tb_post.cpp`: the CPU to PCI buffer and the PCI master against a target that
disconnects, retries and aborts, under a moving grant and latency timer: order,
bursts, FRAME#/IRDY# rules, and cycles held back for a master's data.

`tb/tb_mpost.cpp`: the CPU to memory buffer and the DRAM arbiter with a second
master on the same lines: every read sees the last write.

`tb/tb_pci.cpp`: the PCI master against a target model with every DEVSEL#
speed, wait states, disconnect, retry, target abort and no target, under late
grants; address, byte enables, parity and result of 4000 transactions.

`tb/tb_link.cpp`: processor cycles through the CDC and PCI into the
repository's 82378IB: its ID and a register, an empty slot, both 8259s with an
interrupt acknowledge, ISA reads and writes, a BIOS fetch, and ISA DMA both ways
through the 8237A to DRAM, alone and while the processor reads DRAM or the SIO,
and with a write-back cache over dirty lines, one DMA read of lines the
processor keeps dirtying while it also writes to ISA memory (BOFF#); then all
of it with posting and
bursts on.

`tb/tb_l2.cpp`: the cache controller with SRAMs full of random bits and a DRAM
model: random processor and PCI accesses that collide, in all four sizes, both
policies and both hit timings, flushes with PCI masters in between, and a flat
copy of memory to judge every read and the DRAM after a flush. Directed: PCI
reads and writes of dirty and clean lines.

`tb/tb_mpost.cpp`: the arbiter, the cache and the memory posting buffer wired as
in the chip, with a processor and a PCI master, every size and policy, posting
and read around write.

`tb/tb_dram.cpp`: the DRAM controller against `tb/dram_model.h`, which checks
70 ns part limits and aliases addresses as parts of 9 to 11 address bits do:
clock counts, random traffic under every page mode setting, refresh rates, and
BIOS-style sizing.

`run_oracle.sh` compares every configuration byte except 60-67h (86Box sizes
those from installed memory) and random attribute map programming with 86Box.
The write masks were taken from 86Box, so agreement on them is not independent
evidence. SMRAM, row decode and I/O ports are not compared.

Data: the controller has no data pins. `tb/tb_host.cpp`, `tb/tb_post.cpp`,
`tb/tb_target.cpp`, `tb/tb_mpost.cpp` and `tb/tb_link.cpp` put the real 82423TX
beside it; `tb/tb_l2.cpp` and `tb/tb_dram.cpp` model HD and MD themselves.

BOFF#: the bus master of `tb/bfm486.h` drops a backed off transfer and runs it
again, and puts garbage on the data bus meanwhile. `tb/tb_host.cpp` raises
write backs at random under every kind of cycle. `saturn_486` checks that its
486 model and the chip set never drive the data bus together.
