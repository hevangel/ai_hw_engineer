# Test plan

`tb/tb_main.cpp`: configuration window and PCI addresses, Turbo-Reset, every
register's reset and write masks, status clearing, SMRAM lock, row selection,
every attribute map segment and code, SMRAM access rules.

`tb/tb_host.cpp`: an Intel486 bus master against DRAM and PCI models with
random waits: line fills from each start address, routing by the attribute map
and SMRAM, I/O and configuration forwarding, wide accesses to the registers,
aborts, interrupt acknowledge and special cycles.

`run_oracle.sh` compares every configuration byte except 60-67h (86Box sizes
those from installed memory) and random attribute map programming with 86Box.
The write masks were taken from 86Box, so agreement on them is not independent
evidence. SMRAM, row decode and I/O ports are not compared.
