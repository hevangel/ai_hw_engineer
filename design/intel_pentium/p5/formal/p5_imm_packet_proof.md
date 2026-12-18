# Immediate packet decode proof

This bounded formal suite composes the production `p5_decode` packet collector
with an independent byte-stream and length model. It does not modify RTL or
model instruction execution.

## Reference model

The checker ranges over ModR/M, displacement, immediate, starting PC, and a
symbolic input-gap mode. It independently constructs each encoded byte, then
checks the decoder's opcode, PC, length, and every populated operand byte.
Displacements and immediates are supplied little-endian and checked at their
encoded positions.

Expected packet lengths are:

| Encoding | Header bytes | Displacement bytes | Immediate bytes |
| --- | ---: | ---: | ---: |
| `26 C6 /0` | 3 | 0, 1, or 2 | 1 |
| `26 C7 /0` | 3 | 0, 1, or 2 | 2 |
| `F6 /0` TEST | 2 | 0, 1, or 2 | 1 |
| `F7 /0` TEST | 2 | 0, 1, or 2 | 2 |
| `F6/F7 /2..7` | 2 | 0, 1, or 2 | 0 |

For memory addressing, ModR/M mode `00` with `r/m=110` selects a 16-bit
displacement, mode `01` selects an 8-bit displacement, and mode `10` selects a
16-bit displacement. The ES-prefixed C6/C7 profile is limited to memory forms
and checks every group extension: `/0` must complete as a legal store, while
`/1..7` must complete as unsupported encodings. The F6/F7 profiles constrain
`/0` for TEST proofs and separately range over `/0` plus the defined `/2..7`
functions. Reserved `/1` is not included in that valid-function profile.

## Packet schedule and properties

Each proof has a reset edge and a bounded 22-cycle schedule. Input is either
contiguous or has alternating empty cycles. The source must be accepted one
byte at a time; `byte_ready` must remain asserted until the reference length
has arrived, and neither `valid` nor `unsupported` may complete early. The
output is held until cycle 18, which checks stable output under backpressure,
then legal packets are accepted once. The proof checks exactly one completion
under this finite schedule.

Named covers exercise `26 C6 07 01`, seven-byte `26 C7 87 34 12 78 56`,
`F6 06 EB 11 40`, `F7 C6 0F 00`, a negative disp8, illegal C6/C7 extensions,
and valid non-TEST F6/F7 group functions. A cover that the decoder cannot
reach is reported as a coverage gap and makes the runner fail.

Two temporary decoder mutations are checked against the same assertions: one
that suppresses packet completion and one that shortens F7 /0 immediate
length. Both must yield a SAT counterexample and VCD under ignored `work/`.

## Run

From this directory, use the project-pinned Yosys binary:

```sh
YOSYS=/opt/yosys/bin/yosys scripts/run_imm_packet_formal.sh
```

The runner returns nonzero if any baseline assertion fails or any required
cover is unreachable. It still completes the remaining proofs and mutation
checks, then leaves logs and counterexamples in `work/imm-packet-formal/` for
inspection.

## Results

The suite was run against the unchanged production decoder with Yosys 0.52.
Six of ten universal profiles pass: ES:C6, ES:C7, F6 /0 TEST, F7 /0 TEST, and
the illegal ES:C6 and ES:C7 extension profiles. These confirm immediate and
displacement byte extraction, length, PC, packet completion, stalls, and
unsupported completion for the tested profiles. Both mutation checks produce
the expected counterexamples, showing that the assertions detect a suppressed
completion and a wrong F7 immediate length.

Four universal proofs expose a baseline F6/F7 defect. The smallest
reproducible byte streams are:

| Bytes | Encoding | Expected | Decoder result |
| --- | --- | --- | --- |
| `F6 10` | `/2` NOT byte `[BX+SI]` | 2 bytes | Reports length 3 and keeps `byte_ready` asserted, waiting for one extra byte |
| `F7 10` | `/2` NOT word `[BX+SI]` | 2 bytes | Reports length 4 and keeps `byte_ready` asserted, waiting for two extra bytes |

The unrestricted memory profiles also produce `F6 A6 B8 64` (`/4` MUL byte,
disp16; expected length 4, decoder length 5) and `F7 16 01 00` (`/2` NOT
word, direct disp16; expected length 4, decoder length 6). Since the decoder
waits for these spurious immediate bytes, both `f6-other-valid-group` and
`f7-other-valid-group` packet-completion covers are unreachable. The formal
runner preserves all four counterexample VCDs under
`work/imm-packet-formal/counterexamples/` and fails its exit status while these
decoder defects remain.

The installed project-pinned Yosys version is 0.69. A 0.69 image was built,
but the container could not be started because Docker's VFS storage was full;
the completed run used Yosys 0.52 from the Ubuntu snapshot. The pinned 0.69
execution therefore remains unverified. The suite does not change production
RTL.
