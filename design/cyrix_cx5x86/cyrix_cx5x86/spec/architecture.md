# Cyrix 5x86 internal architecture

Checked against four documents:

- **Paper**: Benke and Brightman, Cyrix, order 94220-00, August 1995.
  [PDF](https://www.ardent-tool.com/CPU/docs/Cyrix/5x86/5X-DPAPR.pdf)
- **DB**: 5x86 data book, order 94192-00, July 1995 (abridged copy).
  [PDF](https://bitsavers.mirrorservice.org/components/cyrix/94192-00_5x86_199507.pdf)
- **BG**: BIOS Writer's Guide, order 94246-00, October 1995.
  [PDF](https://bitsavers.mirrorservice.org/components/cyrix/94246-00_5x86_CPU_BIOS_Writers_Guide_199510.pdf)
- **MPR**: Microprocessor Report, 10 July 1995.
  [PDF](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/090901.pdf)

## Pipeline (Paper, DB §1.2, MPR Figure 1)

Single issue, in order, six stages.

| Stage | Work |
| --- | --- |
| IF | Read the BTB, predict, fetch into a 48-byte buffer (three 16-byte lines; 128-bit fetch path; 8 bytes a clock to decode) |
| ID | Determine length and type; at most one instruction a clock |
| AC1 | Calculate the memory address |
| AC2 | TLB and segment checks, cache and register-file access; issue to the FPU |
| EX | ALU, microcode, branch resolution |
| WB | Register write, or hand a store to the load/store unit |

Because the cache is read in AC2, an arithmetic instruction with a memory
operand that hits does not stall.

## Branch prediction

- 128-entry branch target buffer with four-state history. It points at the
  cache line that holds the target.
- 8-entry return address stack for RET (depth from MPR).
- A correctly predicted branch takes one clock.
- `PCR0.BTB_EN`, `RSTK_EN` and `LOOP_EN` are **0 at reset**, so prediction is
  off until software enables it (BG §4.1). BG Table 4-9 tells BIOS writers to
  leave all three off on the steppings it covers.

## Load/store unit

Three-deep load queue and four-deep store queue, loads may pass stores, pending
store data is forwarded to later loads, and self-modifying code is checked.
`PCR0.LSSER` forces program order; 640K–1M is always in order.

## Cache

16 KB unified, four-way, 256 sets, 16-byte lines, single ported. Each line has
one valid bit and **four dirty bits, one per doubleword**. Fill, flush and
HITM buffers move a whole line in one clock. Three or more dirty doublewords
are written back as a burst. The data port is 64 bits.

## Other units

32-entry TLB. An x87 unit that runs in parallel with the integer pipeline. A
32-bit 486 bus with optional linear burst order.

## Where the sources disagree

| Point | One source | Another | Model choice |
| --- | --- | --- | --- |
| Mispredict penalty | 5 clocks (Paper, DB) | 4 clocks (MPR) | 5, the manufacturer |
| Conditional branch that misses the BTB | Predicted not taken (Paper) | Predicted from the opcode (DB) | Not taken; unresolved |

## What existing repository models do not match

- The shared 386/486 core has no pipeline and no branch prediction.
- `intel_80486dx` is a five-stage pipeline that reads its cache in EX, with no
  second address stage, BTB or return stack, and lacks some instructions.
- The Am5x86 cache tracks MESI state per line, not dirty doublewords.
