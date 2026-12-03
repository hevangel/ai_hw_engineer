# IBM System/360 Model 30 (2030F)

Functional RTL reconstruction of an **IBM System/360 Model 30** (2030F configuration: 64 KiB core main storage, Channel 0 Multiplexer + Channel 1 Selector, 2030 Operator Control Panel, and all six classic peripherals), built directly from the shared chips in [`design/ibm_system360/`](../../design/ibm_system360/):

- **Processing Unit + Channel Subsystem**: `ibm_s360_cpu` (all 140 instructions of A22-6821-7, hexadecimal floating point, decimal/EDIT, storage protection keys, CAW/CCW/CSW engine with `Read Backward`, I/O and external interruptions, standalone IPL).
- **Channel 0 (Multiplexer)**: `0x00C` IBM 2540 Card Reader, `0x00D` IBM 2540 Card Punch, `0x00E` IBM 1403-N1 Line Printer, `0x01F` IBM 1052-7 Operator Console.
- **Channel 1 (Selector 1)**: `0x180` IBM 2400 Magnetic Tape / 2803 CU (AWS-format backing store), `0x190` IBM 2311 Disk Storage Drive / 2841 CU (CKD backing store).
- **2030 Operator Control Panel**: `SYSTEM RESET`, `LOAD` (IPL) + `LOAD UNIT` thumbwheels (`0x00C` / `0x180` / `0x190`), `START`, `STOP`, `DISPLAY`/`ALTER` core storage, `INTERRUPT` key, and live status lamps (`SYSTEM`, `MANUAL`, `WAIT`, `LOAD`).

Announced by IBM on **7 April 1964** and first delivered in **1965** as the entry-level general-purpose System/360 model (see [`design/ibm_system360/spec/sources.md`](../../design/ibm_system360/spec/sources.md) for primary A22-6821-7 / A22-6862 references and secondary model-date provenance; per-model Functional Characteristics primary citation remains tracked in `#381`/`#393`).

## Web interface and waveform

A browser web front panel and waveform capture (`host/` + `assets/web-interface-waveform.jpg`) are **not yet implemented** in this initial RTL system integration milestone (tracked in `#413`); therefore no screenshot is included. All hardware verification currently runs headlessly via Verilator and Yosys.

## Run

Run all Model 30 verification gates (strict Verilator `-Wall` lint, self-checking system simulation across all 6 peripherals and Card/Disk/Tape IPL, and Yosys synthesis + latch check) from the repository root using the project Docker image:

```sh
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD:/work" -w /work/system/ibm_s360_model30 \
    ai-hw-engineer:latest sh ./scripts/run_all.sh
```

No external copyrighted IBM firmware or OS images are required; the self-checking system testbench (`tb/tb_ibm_s360_model30.sv`) uses original hand-assembled S/360 programs.

## Verification and boundaries

- **Verified**: 2030 front-panel `MANUAL` `ALTER`/`DISPLAY`, `START`/`STOP`, `WAIT` lamp, `INTERRUPT` key external interruption (`0x18`/`0x58`), standalone **Card IPL (`0x00C`)** driving 1052 Console + 2540 Punch, standalone **Disk IPL (`0x190`)** reading 2311 CKD records and printing on 1403, standalone **Tape IPL (`0x180`)** printing on 1403 with Form Feed, and Yosys structural synthesis with zero latches.
- **Not yet implemented / boundaries**: 2030 CCROS microcode and 1.5 µs core timing (`#388`), browser front panel and waveform viewer (`#413`), and historical BOS/360 / DOS/360 OS boot regressions (`#429`).

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Verification plan](plans/testplan.md)
- [Verification report](report/final_report.md)
