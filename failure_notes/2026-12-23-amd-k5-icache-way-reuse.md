# AMD K5: a prefetch line was written back over another line's cache way

## What broke

`design/amd_k5/amd_k5`, found on 2026-12-23 while booting the Doom shareware
disk on the PC board bench. DOS/4GW 1.95 printed its banner, then an endless
row of `D`: a `JMP` in its 16-bit protected-mode code took vector 13, and each
attempt to print the fatal error message faulted again. A pipeline trace
showed that the processor had decoded bytes that were not in memory at that
address. The instruction cache had returned another line.

## Root cause

`src/k5_fetch.sv` keeps two prefetch lines. A line that came from, or was
saved to, the instruction cache remembers its way (`inc`, `way`), so that its
predecode bits can be written back later. When the other prefetch line was
saved to the same set and the replacement counter chose that way, the
remembered way was not withdrawn. The later write-back stored the old line's
bytes and linear tag in a way whose physical tag named the new line. After the
next change of linear tags the physical tag still hit, and the wrong bytes ran.

Reading the rest of the path turned up three more defects:

- `src/k5_mem.sv` granted a save (`ia_ok`) in the clock in which it started a
  halt, Stop Grant or interrupt acknowledge cycle, but then did not write the
  physical tag.
- A line could be read from the cache in the clock in which its way was
  replaced, with the same result as the root cause.
- One physical line fetched through two linear addresses could occupy two
  ways, of which a snoop or a store would invalidate one.

The new tag check then stopped a Doom run after 213 million CLK and showed a
fifth: a line copied from the cache into a prefetch line in the clock in which
a snoop, a store or an alias invalidated its way kept its copy, and could later
mark the way valid again. The load now waits one clock.

## Why verification did not catch it

- The system programs run from the BIOS ROM area, which the bench, like a PC,
  answers with KEN# high. Hardly any of their code was ever in the instruction
  cache. All 117 combinations of program and bus variation passed.
- The random lockstep programs are cacheable but short and contiguous: no two
  of their lines compete for one set.
- The bench's snoops went to data pages: one in about 3,000 hit a line.
- The formal properties cover the ALU, reservation stations, bus interface and
  test access port, not the agreement of the two tag arrays.

## Fix and re-verification

The remembered way is withdrawn, by dropping the prefetch line, when its way
is given to another line; a cache read of a way being replaced waits one
clock; a save is not granted while another bus operation starts; and saving a
line invalidates the same physical line in any other way.

`k5icache` in `tb/k5_programs.py` fails on the old RTL (wrong sums in three of
nine bus variations with the new checks removed, all but one with them) and
passes on the new RTL. The 126 program and bus combinations, the pin tests,
checker mode, 1500 transcendental operations, the instruction timing table and
32 lockstep runs were repeated, and all twelve system programs on Models 0, 2
and 3. DOS/4GW then started Doom.

## Prevention

- `tb/tb_k5.sv` checks in every simulation that each linear tag has a physical
  tag, that no physical line is in two ways, and that a prefetch line's way
  holds that line.
- `k5icache` runs from RAM: 512 lines that fill the cache, a halt at each
  offset of two lines never fetched before, a change of CR3 that leaves only
  the physical tags, and code in twelve pages that compete for a few sets.
- Half of the bench's snoops now go to recently fetched code; more than a
  quarter hit. `run_sim.sh` repeats `k5icache` this way with 160 seeds. One of 24
  seeds found the fifth defect.
- Rule: a cache test counts only if the code or data it uses is cacheable in
  the bench and more lines compete for a set than there are ways.
