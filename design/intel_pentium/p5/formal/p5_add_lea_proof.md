# Bounded ADD, LEA, decode and offset proof

`p5_add_lea_props.sv` composes the production `p5_decode` packet collector
with production `p5_ea16`. The reference byte stream, instruction lengths,
and 16-bit address equations are written independently from Intel
241430-004, Chapter 25. The harness does not instantiate `p5_scalar` or
model ALU flags, register writes, memory requests, or retirement behavior.

## Encodings and reference model

The symbolic opcode selector chooses unprefixed `83 /0 ADD r/m16,imm8` or
`8D /r LEA r16,m`. ModR/M is symbolic. For ADD, the only assumption is
`ModR/M.reg == 0`; all `mod` and `r/m` values are quantified, including
register ADD. For LEA, all destination fields and memory forms are quantified;
`mod == 3` is deliberately unconstrained and must be reported as unsupported.
The harness also ranges over 16-bit base/index registers, 16-bit displacement,
8-bit immediate, starting PC, segment bases, and contiguous versus gapped
source input.

Expected lengths are `2 + displacement_bytes` for LEA and one byte longer
for ADD. In 16-bit addressing, `mod=00,r/m=110` has a direct disp16;
`mod=01` has a signed disp8; `mod=10` has a disp16; and `mod=11` has no
displacement. The 83 immediate follows the displacement, little-endian
displacement bytes are preserved, and the immediate byte is checked both at
its extracted packet position and after independent sign extension. The
decoder's packet PC, opcode, length, populated operand bytes, and zeroed
unused operand bytes are all asserted.

For `p5_ea16`, the reference model independently selects BX+SI, BX+DI,
BP+SI, BP+DI, SI, DI, direct disp16, or BX. Disp8 sign extension and
16-bit offset wrap happen before adding the selected segment base. BP forms
use SS; direct disp16 and non-BP forms use DS. The linear effective address
is checked for memory packets. LEA is checked against the wrapped 16-bit
offset output, without adding DS/SS base. This is a decoder/address-unit
proof boundary: it confirms the LEA value available from `p5_ea16`, but does
not claim that scalar execution writes it to the selected GPR.

## Bounded protocol and strict checks

Each run has one reset edge and a 22-step SAT bound. A symbolic source sends
one byte per ready handshake, either continuously or with alternating empty
cycles. Assertions require `byte_ready` until the independently calculated
length has arrived, forbid early valid/unsupported output, and require exactly
one completion at cycle 18. Supported packets are accepted at cycle 18;
register LEA remains unsupported and unaccepted. All completed output fields
must remain stable during backpressure; the proof requires at least four
held cycles before the deadline. The deadline is a harness schedule, not a
claim about Pentium cycle timing.

The named reachable witnesses cover:

- `83 46 E8 08`, using BP/SS and address `17456h`;
- `83 46 E8 FF`, with a negative sign-extended immediate;
- `8D 46 EA` and `8D 46 F2`, returning wrapped BP offsets `14D4h` and `14DCh`;
- direct `disp16` with DS selection;
- 16-bit offset wrap at `BX=FFFFh` plus disp8 `01h`;
- register `83 /0`, rejected register-form LEA, and both input schedules.

The runner also makes two temporary mutants under ignored `work/`:

1. Suppress `valid` for every instruction; the packet completion assertions
   must produce a counterexample.
2. Zero-extend a negative disp8 in a temporary `p5_ea16`; the independent
   offset assertion must produce a counterexample.

The runner exits nonzero for any baseline assertion failure, unreachable
required witness, or escaped mutation. Logs and VCDs remain in
`work/add-lea-formal/` for diagnosis.

## Run

From `design/intel_pentium/p5` with Yosys on `PATH`:

```sh
scripts/run_add_lea_formal.sh
```

Or select an explicit binary:

```sh
YOSYS=/path/to/yosys scripts/run_add_lea_formal.sh
```

## Results

Run on the cached `p5-yosys:apt` image, Yosys 0.52:

```sh
env -u DOCKER_HOST -u DOCKER_CONTEXT -u DOCKER_TLS -u DOCKER_TLS_VERIFY \
  -u DOCKER_CERT_PATH docker --host=unix:///var/run/docker.sock run --rm \
  -v /workspace/ai_hw_engineer/worktree/p5-add-lea-proof:/repo \
  -w /repo/design/intel_pentium/p5 p5-yosys:apt scripts/run_add_lea_formal.sh
```

Results: both universal profiles passed (`add-83-0`, `lea-8d-r`); all ten
named witnesses were reachable; both mutations produced counterexamples; the
runner exited 0. The required `83 46 E8 08` witness decoded length 4 and
selected SS offset `1526h`, linear address `17456h`. LEA witnesses returned
`14D4h` for `8D 46 EA`, `14DCh` for `8D 46 F2`, the direct `disp16` value,
and wrapped `0000h` for `BX=FFFFh` plus disp8 `01h`. The register ADD witness
accepted sign-extended `80h`; register-form LEA was rejected.

Mutation sensitivity was demonstrated by suppressing `valid` on register
ADD (`83 C0 80`), which leaves three bytes collected without any packet
completion, and by zero-extending disp8 in temporary `p5_ea16`. For
`8D 46 FF`, `BP=7416h`, `SS=00010000h`, and `DS=00020000h`, the correct
offset/address are `7415h` / `00017415h`; the mutant produces `7515h` /
`00017515h`. Both VCDs are retained under `work/add-lea-formal/mutations/`.

Related regressions also passed on the same Yosys image:

- `scripts/run_word_ea_formal.sh`: universal word decode/EA assertions,
  64 opcode/mode/r/m witnesses, five named witnesses, and both mutations.
- `scripts/run_imm_packet_formal.sh`: 10 universal profiles, nine coverage
  goals, and both mutations.

No production defect was found in the proved decoder or address-unit scope.
Scalar LEA register writeback, ADD execution/flags, bus behavior, and segment
checks remain outside this harness. The run used Yosys 0.52; the project
Dockerfile pins Yosys 0.69, which was not run in this environment.
