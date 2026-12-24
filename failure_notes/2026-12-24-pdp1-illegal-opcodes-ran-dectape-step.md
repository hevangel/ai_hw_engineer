# 2026-12-24: PDP-1 unused opcodes ran a DECtape step instead of halting

## What broke

On the Am29xx PDP-1, the unused opcodes 00, 05, 06, 17 and 36 must halt
with the illegal-instruction indication (spec A9). Instead they did
nothing and the machine went on to the next instruction.

Found by the PDP-1 Rust emulator in ai_sw_engineer, which was compared
with the RTL instruction by instruction on the random programs from
`gen_fuzz.py`. The emulator halted where 79 of 300 programs reached
`xct 242`. That word, `010205`, is opcode 00 with the indirect bit; the
generator meant it as an `and` but wrote the wrong octal. The RTL ran on.
SIMH halts there too ("Undefined instruction").

## Root cause

The microsequencer's dispatch ROM sends any opcode outside the profile to
a fixed microaddress, 0x0F0. The illegal-instruction handler used to be
there. When the Type 550 DECtape was added, its event handler (`DTEV0`)
was placed at 0x0F0 and `ILLEGAL` moved elsewhere. Nothing tied the ROM's
constant to the label. So an unused opcode ran a DECtape event phase and
returned to fetch.

## Why verification did not catch it

- No directed test executed an unused opcode. The spec named "directed
  test" as A9's validation, but no such test existed.
- `oracle_compare.py` compared the RTL and SIMH traces over the shorter of
  the two. SIMH halted at the illegal word and the RTL ran on, so 79
  programs "matched" with traces of different lengths. The lengths were
  printed but not checked.
- No authentic program uses these opcodes.

## Fix and re-verification

- The dispatch ROM's default is now `SLOT_00` (0x100), whose word jumps to
  `ILLEGAL` by label, so a moved handler cannot be missed again.
- New `scripts/test_illegal.py` (in `run_all.sh`) covers all five opcodes,
  each direct and through `xct`, with and without the indirect bit: 20
  cases. Each must halt with the illegal flag at the next address, with AC
  unchanged. It fails on the old RTL.
- `oracle_compare.py` now fails when the two traces differ in length.
- Fuzz seed 1 (100 programs) matches SIMH under the stricter compare.

## Prevention

- A comparison must fail when one side stops early; a matching prefix is
  not a match.
- Hard-coded microaddresses in RTL must name a label the assembler checks,
  or be a word whose only job is to jump to the label.
- Each assumption's "validation" column must name a test that exists.
