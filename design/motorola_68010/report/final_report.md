# Final Design Report — Motorola MC68010

## 1. Executive Summary

The Motorola MC68010 architectural core (`src/motorola_68010.sv`) extends
the verified MC68000 RTL core with the MC68010 control registers,
instructions, privilege rules, and Format `$0` exception framing.

- **Directed Verilator testbench** (`tb/tb_m68010.cpp`): **14 / 14 PASS**
- **Verilator lint** (`--lint-only -Wall -Wno-UNUSEDSIGNAL`): **PASS**
- **Yosys 0.33** (`read_verilog -sv; hierarchy -check -top motorola_68010; check`): **PASS**

## 2. Verified MC68010 features

| # | Test | Result |
|---:|---|---|
| 1 | `MOVEC` write/read `VBR`, `SFC`, `DFC` | PASS |
| 2 | `MOVEC` user mode → Privilege Violation (vec 8) via `VBR` + Format `$0` frame | PASS |
| 3 | `MOVEC` invalid `Rc` → Illegal Instruction (vec 4) via `VBR` | PASS |
| 4 | `MOVE from SR` privileged in user mode (vec 8) | PASS |
| 5 | `MOVE from SR` succeeds in supervisor mode | PASS |
| 6 | `MOVE from CCR` unprivileged in user mode | PASS |
| 7 | `RTD #+8` pops PC and adjusts SP | PASS |
| 8 | `RTD #-4` sign-extends negative displacement | PASS |
| 9 | `BKPT #3` → Illegal Instruction (vec 4) via `VBR` | PASS |
| 10 | `MOVES.L` drives `DFC` on write and `SFC` on read | PASS |
| 11 | `MOVES` in user mode → Privilege Violation (vec 8) | PASS |
| 12 | `TRAP #3` Format `$0` frame + `RTE` round-trip via `VBR` | PASS |
| 13 | `RTE` invalid format → Format Error (vec 14) via `VBR` | PASS |
| 14 | Core ISA sanity (`MOVEQ`, `MULU`, iterative `DIVU`) | PASS |

## 3. Reproduction

```sh
sh design/motorola_68010/scripts/run_all.sh
```

## 4. Known limits / open items

- Full Format `$8` (29-word) Group 0 Bus/Address Error continuation frames
  are not modeled yet.
- Loop mode (`DBcc` prefetch optimization) is architecturally transparent
  on the functional transaction bus.
- Yosys 0.33 full `proc`/`synth` is slow due to `proc_prune` on the single
  `always_ff`; splitting ALU helpers into combinational submodules is a
  follow-up.
- Formal properties (`formal/`) and a real historical software regression
  remain open before final sign-off.
