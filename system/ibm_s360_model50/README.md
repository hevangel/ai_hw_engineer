# IBM System/360 Model 50 (2050G)

Functional RTL reconstruction of an **IBM System/360 Model 50** (2050G configuration: 128 KiB core main storage with 64 × 2 KiB storage-protection blocks, Channel 0 Multiplexer + Selector Channel 1 + Selector Channel 2, 2050 Operator Control Panel, and eight classic peripherals), built directly from the shared chips in [`design/ibm_system360/`](../../design/ibm_system360/):

- **Processing Unit + 3-Channel Subsystem**: `ibm_s360_cpu` (`MEM_SIZE_BYTES = 24'h02_0000`, all 140 instructions of A22-6821-7, hexadecimal floating point, decimal/EDIT, 64 storage-key blocks, CAW/CCW/CSW engine with `Read Backward`, I/O and external interruptions, standalone IPL).
- **Channel 0 (Multiplexer)**: `0x00C` IBM 2540 Card Reader, `0x00D` IBM 2540 Card Punch, `0x00E` IBM 1403-N1 Line Printer, `0x01F` IBM 1052-7 Operator Console.
- **Channel 1 (Selector 1)**: `0x190` IBM 2311 Disk Drive #0 (`SYSRES`) and `0x191` IBM 2311 Disk Drive #1 (`WORK01`) / 2841 CU (CKD backing stores).
- **Channel 2 (Selector 2)**: `0x280` IBM 2400 Magnetic Tape #0 and `0x281` IBM 2400 Magnetic Tape #1 / 2803 CU (AWS backing stores).
- **2050 Operator Control Panel**: `SYSTEM RESET` (preserving core storage, GPRs/FPRs, and 2540 hopper), `LOAD` (IPL) + `LOAD UNIT` switches (`0x00C` / `0x190` / `0x191` / `0x280` / `0x281`), `START`/`STOP` pause/resume, bounds-checked 128 KiB `DISPLAY`/`ALTER`, `INTERRUPT` key (`0x0040`), location `0x50` interval timer (`0x0080`), and live status lamps (`SYSTEM`, `MANUAL`, `WAIT`, `LOAD`).

Announced by IBM on **7 April 1964** and first delivered in **1965** as the mid-range general-purpose System/360 model (IBM Form A22-6898; see [`design/ibm_system360/spec/sources.md`](../../design/ibm_system360/spec/sources.md) for primary A22-6821-7 / A22-6862 references).

## Web interface and waveform

![Model 50 front panel after the demo and FST capture](assets/web-interface.jpg)

After launching the panel, choose **LOAD & RUN CARD IPL (00C)** and then
**CAPTURE 200 CYCLES (FST)**. This browser capture shows the resulting
registers and capture version. The waveform opens separately in Surfer.
Use **Tutorial** to explore this model’s architecture.

Launch the local web front panel, Verilator RTL backend, and FST waveform server:

```sh
sh system/ibm_s360_model50/scripts/run_system.sh
```

The server binds to `http://127.0.0.1:8350` (configurable via `MODEL50_PORT`), serves the interactive front panel (`host/web/`), exposes `/waveform.fst` for FST waveform capture (and `/surfer/?load_url=/waveform.fst` when Surfer is installed in `/opt/surfer/webapp`), and is verified end-to-end by `python3 system/ibm_s360_model50/scripts/test_backend.py`.
## Run

Run all Model 50 verification gates (strict Verilator `-Wall` lint, self-checking 4-test system simulation across all 3 channels and 8 peripherals, and Yosys synthesis + zero-latch check) from the repository root using the project Docker image:

```sh
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD:/work" -w /work/system/ibm_s360_model50 \
    ai-hw-engineer:latest sh ./scripts/run_all.sh
```

No external copyrighted IBM firmware or OS images are required; the testbench (`tb/tb_ibm_s360_model50.sv`) uses original hand-assembled S/360 programs.

## Verification and boundaries

- **Verified**: 128 KiB upper-core execution (`0x018000`) & bounds-checked `ALTER`/`DISPLAY` (`0x020000` non-aliasing), `STOP`/`START` resume preserving GPRs, `INTERRUPT` key (`0x0040`), Selector Channel 1 dual-disk IPL (`0x190` `SYSRES` -> copy to `0x191` `WORK01` -> read back -> 1403 print), Selector Channel 2 dual-tape IPL (`0x280` -> write/rewind/read `0x281` via upper core `0x015000` -> 1052 console echo), Card IPL (`0x00C`) -> 2540 punch (`0x00D`), failed-IPL `LOAD` lamp retention (`0x299`), and Yosys structural synthesis (`MEM_WORDS=256` smoke, zero latches).
- **Not yet implemented / boundaries**: 2050 ROS microcode and 2.0 µs core timing (`#388`), browser web front panel / waveform viewer, and historical DOS/360 or OS/360 boot regressions (`#431`, `#432`).

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Verification plan](plans/testplan.md)
- [Verification report](report/final_report.md)
