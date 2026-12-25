# Test plan

`tb/tb_main.cpp`: configuration window and PCI addresses, Turbo-Reset, every
register's reset and write masks, status clearing, SMRAM lock, row selection,
every attribute map segment and code, SMRAM access rules.

`run_oracle.sh` compares every configuration byte except 60-67h (86Box sizes
those from installed memory) and random attribute map programming with 86Box.
The write masks were taken from 86Box, so agreement on them is not independent
evidence. SMRAM, row decode and I/O ports are not compared.
