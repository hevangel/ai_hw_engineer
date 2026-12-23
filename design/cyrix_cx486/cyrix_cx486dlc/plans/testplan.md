# Cx486DLC test plan

| Level | What it checks | Oracle |
| --- | --- | --- |
| Pin program (`common/tb/m05_program.s`, `tb_m05.sv`) | Reset state, configuration ports, cache hits and fills, NC regions, KEN#, FLUSH#, A20M#, HOLD/BARB, INVD | Expected values derived from the data sheet |
| Random front end (`common/tb/m05_oracle.py`, `tb_m05_front.sv`) | 5 seeds of 40,000 transactions | Python model written from the data sheet |
| Real software (`system/linux_1_2_13`) | Slackware 3.0 Linux 1.2.13 boots with the cache enabled | Kernel reaches user space and prints its checks |

The model and the RTL have the same author, so the oracle is a separate
implementation, not an independent reading of the source.
