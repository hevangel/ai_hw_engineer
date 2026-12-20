# Word ModR/M decode and effective address proof

`p5_word_ea_props.sv` composes the production `p5_decode` and `p5_ea16`
modules. The connection from the decoder packet to the address unit matches
`p5_scalar`: ModR/M is `operand[7:0]`, displacement is `operand[23:8]`, and
the basic word ADD/SUB destination selects `ModR/M.r/m`. The harness does not
copy either implementation into the expected-result logic.

## Architectural basis

The reference equations follow the [Intel Pentium Processor Family
Developer's Manual, Volume 3, Order Number 241430-004](https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf),
Chapter 25 instruction descriptions and 16-bit addressing tables:

- `00` selects BX+SI, BX+DI, BP+SI, BP+DI, SI, DI, direct disp16 for r/m=6,
  or BX.
- `01` adds a sign-extended disp8; `10` adds disp16. For `00`/r/m=6 the
  disp16 is the direct offset and does not use BP.
- BP-based forms select SS. Other forms, including direct disp16, select DS.
- The 16-bit effective offset wraps modulo 65536 before the segment base is
  added. The final address is the selected cached base plus the zero-extended
  16-bit offset.
- `11` is a register operand; the scalar's memory access gate must stay
  inactive. The address unit's combinational address is not consumed for this
  case.

The plan's three Sol 1 witnesses
are used as reachable end-to-end examples, not as the source of the general
expected-address equations.

## Proof boundary and limits

Yosys proves all assertions for 16 sequential steps with no assumptions on
register values, segment bases, or displacement. The only opcode assumption
restricts the instruction to `01 /r` (ADD r/m16,r16) or `29 /r` (SUB
r/m16,r16). The packet source sends exactly the bytes required by the mode,
in little-endian displacement order, with a valid-low bubble between every
byte. After decode, it holds `accept` low until a fixed checkpoint so output
stability is checked through repeated backpressure cycles. For each symbolic
encoding, the packet must complete exactly once at harness cycle 12,
after at least four stalled cycles. This deadline follows from the fixed
test stimulus. Assertions check
the packet PC, decoded opcode, length, operand bytes and zeroed unused packet
bits, unsupported status, input readiness, bubble observation, and stable
decoder outputs. They also compare the selected segment, wrapped offset, and
final address against independent combinational equations.

The universal proof quantifies over all 256 ModR/M values, including all
`reg` field values. The runner additionally requires reachable bounded
traces for both opcodes and every `(mode,r/m)` pair using `reg=0` (64 traces),
covering all memory forms and the register-mode distinction. Five named
reachable traces pin down the three Sol 1 instruction encodings, a negative
disp8, and offset wrapping. Two deliberately faulty temporary copies must
produce counterexamples for wrong BP segment selection and zero-extension of
a negative disp8. The temporary mutants and all generated traces live under
ignored `work/`.

The wrap witness uses `01 47 01` with `BX=FFFFh`: the signed disp8 addition
produces the 16-bit offset `0000h` before the DS base `00010000h` is added,
giving the final address `00010000h`.

The two sensitivity counterexamples are fully specified here. For `01 76 06`
with `BP=7416h`, `SS=00010000h` and `DS=00020000h`, the correct offset is
`741Ch` and the correct linear address is `0001741Ch`; a mutant that selects
DS for BP addressing returns `0002741Ch`. For `01 46 FF` with `BP=7416h` and
`SS=00010000h`, signed disp8 gives offset `7415h` and address `00017415h`; a
mutant that zero-extends `FFh` gives offset `7515h` and address `00017515h`.
Each mutation proof asserts the general decode/address properties and emits a
VCD counterexample in `work/word-ea-formal/mutations/`.

The proof covers the decoder and address unit. The harness models
the scalar's register-mode memory qualifier locally. It does not
instantiate `p5_scalar` or verify bus transactions, segment caches,
limits, privilege checks, paging or instruction fetch across boundaries.

## Run

From `design/intel_pentium/p5` with Yosys on `PATH`:

```sh
scripts/run_word_ea_formal.sh
```

Or select an explicit Yosys binary:

```sh
YOSYS=/path/to/yosys scripts/run_word_ea_formal.sh
```

The script exits nonzero unless the universal assertions pass, all 64
opcode/mode/r/m witnesses and all five named witnesses are reachable, and
both deliberate mutants are rejected. Its proof log and VCD counterexamples
are written to `work/word-ea-formal/`.

For the existing shared formal regressions, run:

```sh
scripts/run_formal.sh
```
