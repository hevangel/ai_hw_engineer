# Sources

All files live in the ignored `work/am29xxx_refs/` directory of the task
worktree. SHA256s recorded at extraction time (series survey:
`work/am29xxx_refs/_survey/README.md`).

| File | SHA256 (prefix) | Role |
| --- | --- | --- |
| `1990_AMD_29K_Family_Data_Book.pdf` | `81edb8df4b8d6c6` (full: 81edb8df4b8d6c6422a38796ca8967408100113ad2ff129bbe6b507eacad80eb) | Primary contract: the Am29000 Data Sheet, Publication # 09075 Rev. C Amendment 0 (November 1989), book pages 1-3..1-111 = PDF pages 9..117 of the 1990 Data Book. Extracted text: `am29000_ds.txt` (`===== PDF n (book 1-k) =====` markers); rendered pin/figure pages: `a00p*.png`. |
| `1987_Am29000_Users_Manual.pdf` | `6028d51c39f16cb5` | The full programming manual (instruction semantics, register models, exception detail) — cross-reference for behavior the datasheet summarizes. |
| `work/_bs_am29000/` (nanochess 29000 emulator, surveyed under `_survey/`) | — | Third-party behavior cross-reference for the independent-oracle requirement (issue #158 acceptance). License and provenance recorded in the survey. |

Key contract facts from the datasheet (book page refs):

- Full 32-bit three-bus architecture; 23 MIPS sustained at 33 MHz;
  33/25/20/16 MHz grades (p. 1-3).
- 4-gigabyte virtual address space, demand paging; concurrent
  instruction and data accesses; burst-mode support; 192 GPRs;
  512-byte Branch Target Cache; 64-entry MMU/TLB; demultiplexed
  pipelined address, instruction and data buses; byte/half-word access
  (p. 1-3).
- Packages: 169-lead PGA (141 signal pins) / 164-lead CQFP (p. 1-7).
- Functional description: cycle time, four-stage pipeline, register
  file, channel (user-defined signals, instruction/data accesses,
  simple/pipelined/burst protocols, arbitration, BINV cancel,
  LOCK), test/development interface, clocks, master/slave,
  coprocessor attachment (TOC pp. 1-5..1-6).
- Registers: GPRs (p. 1-37), TLB registers (p. 1-54); instruction set
  groups (p. 1-57); data formats and external accesses (p. 1-64);
  alignment and byte/half-word accesses (p. 1-70).
- Interrupts/traps: vectors, wait mode, WARN trap, sequencing,
  arithmetic exceptions (pp. 1-75..1-83).
- Memory management: TLB, address translation, reload, entry
  invalidation (pp. 1-84..1-88); channel description and access
  protocols (pp. 1-89..1-99); reset (p. 1-99).
- Electrical: operating ranges, DC, switching characteristics and
  waveforms (pp. 1-101..1-109).
