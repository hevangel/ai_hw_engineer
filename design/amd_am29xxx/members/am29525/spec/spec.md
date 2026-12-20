# Am29525 digital specification

Primary provenance: AMD **Am29524/Am29525** PRELIMINARY chapter
(*1986 Array Processing and Digital Signal Processing Handbook*, p. 134,
**Order # 07593A**, block diagram `BD006020`). Shares the parameterized
implementation (`amd_am29524 #(.VARIANT_9525(1'b1))`) documented in
[`am29524/spec/spec.md`](../../am29524/spec/spec.md).

## Hardware delta vs Am29524

- Dual 8-deep (16-deep cascaded) 8-bit pipeline stacks (`A0..A7`,
  `B0..B7`; 128 flip-flops total) instead of 7-deep stacks.
- Output MUX `S3..S0 = 4'h7` selects `A7` (not `Zero = 8'h00`) and
  `4'hF` selects `B7` (not direct `D` feedthrough), exposing all 16
  internal pipeline stages on `Y0..Y7` in `BD006020`.
- Inherits the explicit `I1..I0` and `S3..S0` assumption ledger entries
  recorded in `am29524/spec/spec.md`.
