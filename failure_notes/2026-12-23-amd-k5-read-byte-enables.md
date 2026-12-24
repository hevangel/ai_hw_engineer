# AMD K5: every cacheable-type read enabled all eight bytes

## What broke

`design/amd_k5/amd_k5`, found on 2026-12-23 by comparing Doom frames with those
QEMU draws from the same disk. The 3D view was identical, but the stone border
and the disk icon had a wrong pattern that repeated every 32 pixels.

## Root cause

Doom copies those pictures inside video memory with VGA write mode 1: a byte
read loads the adapter's latches and a byte write stores them. The bus unit
drove BE7#-BE0# = 00h for each read that could become a line fill. The adapter
kept KEN# high, saw eight bytes requested and left its latches with the last of
them. TRM 18524C p. 5-33 says that the processor drives BE# with the bytes of
the wanted operand, because it does not know yet whether KEN# will make the
read a burst.

## Why verification did not catch it

The value returned to the program was right, as the core picked its bytes from
the full quadword. The protocol monitor checked that BE# is stable and not
empty, not which bytes it names. The bench memory returned all eight bytes
whatever BE# said.

## Fix and re-verification

`src/k5_mem.sv` puts the operand's bytes into fill requests; `src/k5_biu.sv`
checks the parity of all bytes only in a burst (TRM p. 5-56). Eight new checks
in `k5cache` fail on the old RTL and pass on the new RTL, together with the 126
program and bus combinations.

## Prevention

- `k5cache` compares BE# of byte, word and doubleword reads from cacheable and
  uncacheable memory.
- `tb/k5_bus.h` returns A5h in the bytes that a single read did not ask for.
- Rule: a bus test observes each output pin's value, not only the data that
  reaches the program.
