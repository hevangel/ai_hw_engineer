# 2026-12-24: PDP-1 `law i` loaded +N instead of -N

## What broke

On the Am29xx PDP-1, `law i N` (opcode 70 with IR bit 5 set) must load the
one's complement of N into AC. The RTL loaded +N.

Found by an instruction-by-instruction comparison of Spacewar! 3.1 with
SIMH, the external oracle. The two machines diverged 795 instructions after
the game started, at `law i 6` (address 0432). The RTL stored +6 where SIMH
stored 777771. Spacewar! had booted and "run" before, but that check only
compared the core image at the start address and looked for illegal
instructions. It never compared the game's execution.

## Root cause

The microcode's LAW handler tested `IR_IND`, the memory-reference indirect
flag. That flag is forced to 0 for opcodes that are not memory references,
and LAW is one of them. The test could never be true, so the complement
path was dead.

## Why verification did not catch it

- The directed programs and the differential fuzz never used `law i`. The
  fuzz generator emitted only `law N`.
- The assembler, the specification and the handler all described `law i`
  correctly, so a review saw nothing wrong.
- No real program had been compared past its loader.

## Fix and re-verification

`H_LAW` now tests `IR_A12`, the raw IR bit 5. Further changes:

- `tests/operate.pdp1` gains `law i 6` and `law i 0`. It matches SIMH.
- The fuzz generator emits `law i`. 100 programs match SIMH, with 181
  `law i` instructions among them.
- `test_spacewar.py` now compares the game's Type 30 point stream with SIMH,
  using a headless SIMH display build (`system/_shared/simh_display`). The
  points SIMH plotted (29,348 in that run; the count varies with host
  timing) are identical in order.

## Prevention

- Real software must be compared while it runs, not only after loading:
  display points, output or traces.
- Each opcode's bit-5 variant (indirect, inverted skip, shift direction,
  complement, I/O wait) needs its own directed case and fuzz coverage.
  A handler condition that can never be true is a dead path; it should
  show up as unreached microcode.
