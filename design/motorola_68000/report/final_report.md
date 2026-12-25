# Final Design Report — Motorola MC68000 (work in progress)

## 1. Executive Summary

The MC68000 RTL core (`src/motorola_68000.sv`) and Verilator C++
SingleStepTests replay harness (`tb/tb_m68k.cpp`) are implemented and
verified against the full **SingleStepTests 680x0** suite (1,000,060
single-instruction vectors across 124 opcode files).

- **Vector replay**: **999,297 / 1,000,060 passed (99.924%)**
- **Opcode files at 100% (8,065 / 8,065)**: **119 / 124**
- **Verilator lint** (`--lint-only -Wall -Wno-UNUSEDSIGNAL`): **PASS**
- **Yosys generic synthesis**: updated `run_bcd` declarations for Yosys
  0.33 compatibility (see `work/synth/synth.log`).

## 2. Per-suite results

| Opcode file(s) | Pass / Total | Status |
|---|---:|---|
| 119 opcode files (incl. `ADD*`, `ADDX*`, `AND*`, `ASR*`, `ASL.w/l`, `Bcc`, `BCHG/BCLR/BSET/BTST`, `BSR`, `CHK`, `CLR*`, `CMP*`, `DBcc`, `DIVS`, `EOR*`, `EXG`, `EXT*`, `JMP`, `JSR`, `LEA`, `LINK`, `LSL*`, `LSR*`, `MOVE.b`, `MOVE.q`, `MOVEA*`, `MOVEM*`, `MOVEP*`, `MOVEfromSR/USP`, `MOVEtoCCR/SR/USP`, `MULS/MULU`, `NBCD`, `NEG*`, `NEGX*`, `NOP`, `NOT*`, `OR*`, `PEA`, `RESET`, `ROL*`, `ROR*`, `ROXL*`, `ROXR*`, `RTE`, `RTR`, `RTS`, `Scc`, `SUB*`, `SUBX*`, `SWAP`, `TAS`, `TRAP`, `TRAPV`, `TST*`, `UNLINK`, `ABCD`) | 959,735 / 959,735 | **100% PASS** |
| `DIVU` | 8,064 / 8,065 | 1 failing |
| `ASL.b` | 8,063 / 8,065 | 2 failing |
| `SBCD` | 8,037 / 8,065 | 28 failing |
| `MOVE.w` | 7,710 / 8,065 | 355 failing |
| `MOVE.l` | 7,688 / 8,065 | 377 failing |
| **TOTAL** | **999,297 / 1,000,060** | **99.924%** |

## 3. Reproduction

```sh
cd design/motorola_68000
python3 scripts/fetch_vectors.py
python3 scripts/make_68000_vectors.py
verilator --cc --exe --build -j 0 --public-flat-rw -Wno-UNUSEDSIGNAL -O2 \
  --top-module motorola_68000 --Mdir "$PWD/work/obj" \
  "$PWD/src/motorola_68000.sv" "$PWD/tb/tb_m68k.cpp" -o Vmotorola_68000
"$PWD/work/obj/Vmotorola_68000" "$PWD/work/sim" --show-fails 1
```

## 4. Open items

1. Resolve the remaining 763 / 1,000,060 vectors:
   - `MOVE.w` / `MOVE.l`: Group 0 Address Error stacked PC on odd
     destination writes.
   - `SBCD`: non-BCD upper-nibble borrow edge case.
   - `ASL.b` (2 vectors) and `DIVU` (1 vector).
2. Add formal properties (`formal/`) for the sequencer, EA engine, and
   exception framing.
3. Add a real historical software regression before final sign-off.
4. Keep `design/motorola_68000/src/motorola_68000.sv` contract notes:
   prefetch queue, per-opcode cycle counts, and per-cycle `transactions`
   traces are out of contract; `ipl_n` is tied inactive (3'b111).
