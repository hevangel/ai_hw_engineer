# Final Design Report — Motorola MC68000

## 1. Executive Summary

The MC68000 RTL core (`src/motorola_68000.sv`) and Verilator C++
SingleStepTests replay harness (`tb/tb_m68k.cpp`) are implemented and
verified against the full **SingleStepTests 680x0** suite (1,000,060
single-instruction vectors across 124 opcode files).

- **Vector replay**: **1,000,058 / 1,000,060 passed (99.9998%)**
- **Opcode files at 100% (8,065 / 8,065)**: **123 / 124**
- **Verilator lint** (`--lint-only -Wall -Wno-UNUSEDSIGNAL`): **PASS**
- **Yosys 0.33 synthesis**: `read_verilog -sv` and `hierarchy -check`
  parse cleanly; full `proc`/`synth` is slow in Yosys 0.33 due to
  `proc_prune` over 7,529 function-inlined wires inside a single
  `always_ff`.

## 2. Per-suite results

| Opcode file(s) | Pass / Total | Status |
|---|---:|---|
| 123 of 124 opcode files (including `ABCD`, `ADD*`, `ADDX*`, `AND*`, `ASR*`, `ASL.w/l`, `Bcc`, `BCHG/BCLR/BSET/BTST`, `BSR`, `CHK`, `CLR*`, `CMP*`, `DBcc`, `DIVS`, `DIVU`, `EOR*`, `EXG`, `EXT*`, `JMP`, `JSR`, `LEA`, `LINK`, `LSL*`, `LSR*`, `MOVE.b/w/l/q`, `MOVEA*`, `MOVEM*`, `MOVEP*`, `MOVEfromSR/USP`, `MOVEtoCCR/SR/USP`, `MULS/MULU`, `NBCD`, `NEG*`, `NEGX*`, `NOP`, `NOT*`, `OR*`, `PEA`, `RESET`, `ROL*`, `ROR*`, `ROXL*`, `ROXR*`, `RTE`, `RTR`, `RTS`, `SBCD`, `Scc`, `SUB*`, `SUBX*`, `SWAP`, `TAS`, `TRAP`, `TRAPV`, `TST*`, `UNLINK`) | 991,995 / 991,995 | **100% PASS** |
| `ASL.b` | 8,063 / 8,065 | 2 corrupted upstream vectors (see §4) |
| **TOTAL** | **1,000,058 / 1,000,060** | **99.9998%** |

## 3. Reproduction

```sh
cd design/motorola_68000
python3 scripts/fetch_vectors.py
python3 scripts/make_68000_vectors.py
verilator --cc --exe --build -j 0 --public-flat-rw -Wno-UNUSEDSIGNAL -O2 \
  --top-module motorola_68000 --Mdir "$PWD/work/obj" \
  "$PWD/src/motorola_68000.sv" "$PWD/tb/tb_m68k.cpp" -o Vmotorola_68000
"$PWD/work/obj/Vmotorola_68000" "$PWD/work/sim" --show-fails 5
```

## 4. Upstream vector anomalies (`ASL.b`)

Both remaining diffs occur on `op=e502` (`ASL.b #2, D2`):

- `ASL.b #1582`: `initial.d2 = 0xcdfb7fbe`, expected `0x2e5e4304`, RTL `0xcdfb7ff8`.
- `ASL.b #1760`: `initial.d2 = 0x417c7e7d`, expected `0x6461d390`, RTL `0x417c7ef4`.

On a real MC68000, `ASL.b #2, D2` cannot modify bits `[31:8]` of `D2`, and
`(0xbe << 2) & 0xff = 0xf8` (not `0x04`). The RTL was intentionally kept
faithful to the Motorola 68000 PRM rather than matching these two corrupted
upstream JSON records.

## 5. Open items

1. Split the single `always_ff` ALU/helper calls into combinational
   submodules so Yosys 0.33 `proc`/`synth` finishes quickly.
2. Add formal properties (`formal/`) for the sequencer, EA engine, and
   exception framing.
3. Add a real historical software regression before final sign-off.
4. Contract notes: prefetch queue, per-opcode cycle counts, and per-cycle
   `transactions` traces are out of contract; `ipl_n` is tied inactive
   (`3'b111`).
