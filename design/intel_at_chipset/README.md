# Intel 82230 / 82231 AT-Compatible Support Chipset

The **Intel 82230 / 82231** two-chip set integrates the core motherboard glue logic of an IBM PC AT-compatible (80286) system, replacing discrete clock/bus controllers, dual interrupt controllers, RTC/CMOS glue, programmable interval timer, dual DMA controllers, DMA page registers, and refresh/arbitration logic.

**Documentation bound:** August 1988 (Intel *240017-002*, *1989 Intel Microprocessor and Peripheral Handbook Vol. 1*, p. 4-667 / PDF p. 1185).

## Family Members

| Member | Sub-issue | Role | Spec | README | Final Report |
| --- | --- | --- | --- | --- | --- |
| **Intel 82230** | `hevangel/ai_engineer#298` | Control plane: 82284/82288 clock/ready/bus decode, dual cascaded `intel_8259` PICs (`20h/21h`, `A0h/A1h`), RTC/CMOS (`70h/71h`, NMI mask), 80287 `ERROR#` → `IRQ13` latch & `F0h` clear | [spec.md](intel_82230/spec/spec.md) | [README.md](intel_82230/README.md) | [final_report.md](intel_82230/report/final_report.md) |
| **Intel 82231** | `hevangel/ai_engineer#299` | Timing/DMA plane: `intel_8253_8254` (`IS_8254=1`, `40h–43h`), dual cascaded `intel_8237` DMA (`00h–0Fh`, `C0h–DFh`), DMA page latches (`80h–8Fh`), Port `61h` speaker gate & refresh toggle | [spec.md](intel_82231/spec/spec.md) | [README.md](intel_82231/README.md) | [final_report.md](intel_82231/report/final_report.md) |

Parent tracking issue: `hevangel/ai_engineer#203`.

## Reused Verified Peripherals

The family reuses existing repository RTL directly without modification:
- `design/intel_8259/src/intel_8259.sv` (×2 in `intel_82230`)
- `design/intel_8253_8254/src/intel_8253_8254.sv` (in `intel_82231`, `IS_8254=1`)
- `design/intel_8237/src/intel_8237.sv` (×2 in `intel_82231`)

## Verification

Run the full suite from the repository root inside Docker:

```sh
docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" \
  hevangel/ai-hw-engineer:latest sh design/intel_at_chipset/scripts/run_all.sh
```

Individual entry points under `scripts/`:
- `run_lint.sh` — Verilator `--lint-only -Wall` on both chips (`-Wno-TIMESCALEMOD` for `intel_82231` due to `intel_8253_8254.sv`).
- `run_formal.sh` — SymbiYosys `bmc` (depth 12) + `cover` (depth 16) with `smtbmc yices` for both chips.
- `run_sim.sh` — Verilator integrated chipset testbench (`tb/tb_at_chipset.cpp`).
- `run_synth.sh` — Yosys generic synthesis (`check -assert`, 0 `$dlatch`).

## Sources

- Intel *240017-002*, *82230/82231 High Integration AT-Compatible Chip Set*, in *1989 Intel Microprocessor and Peripheral Handbook Vol. 1*, August 1988 (p. 4-667 / PDF p. 1185).
- Date provenance: `By 1988*` represents the earliest located dated Intel handbook edition, not a confirmed first-shipment date.
