# Test plan

| Test | Reference | Checks |
| --- | --- | --- |
| `tb/tb_coherence.sv` | History of each byte with a single writer; knows nothing of MESI | Every read by either master, burst order, bus sizing, BLAST#, LOCK#, HITM# timing, write-back priority, final memory |
| `tb/directed.s`, `tb/tb_am5x86.sv` | Values written from DS and BG; SMRAM slots cross-checked with 86Box | Identification, #UD of RSM and LOADALL, BG Figure 5-1 cache sizing, TR3-TR5, each MESI transition seen from the bus, WBINVD/INVD/FLUSH# cycles, SMM save order and slots, I/O and HALT restart, NMI and SMI# inside SMM, SMBASE relocation, ring-3 paged SMI#, Stop Grant, SRESET, RSM shutdown, INTR at random points of x87 loads and stores, tri-state modes, clock ratio |
| Linux 1.2.13 boot | Unmodified 1995 kernel and shell | Protected mode, paging, interrupts and disk I/O with a snooping second master |
| Doom 1.9 and Quake 1.06 shareware, `scripts/run_games.sh` | Frames that QEMU draws from the same disk, compared pixel by pixel | BIOS, DOS, DOS/4GW and CWSDPMI extenders, switches between real and protected mode, paging, x87 code with interrupts, VGA planar and chained modes, both games' renderers |
| `scripts/run_formal.sh` | See `formal_plan.md` | Handshakes and bus ownership |

Exact continuation is checked for traps (#UD, NMI, INTR, RSM, SRESET): each
handler returns to a labelled instruction and a wrong address fails the test.
