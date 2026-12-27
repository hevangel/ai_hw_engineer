# Mark-8 test plan

All commands are run from the repository root. In the project tool image,
mount the checkout at `/work` and run `sh system/mark_8/scripts/<script>`.

## 1. Strict lint

```sh
sh system/mark_8/scripts/run_lint.sh
```

`verilator --lint-only -Wall` on `mark8.sv` plus the reused 8008 sources. Any
warning is a failure. Expected output: `Mark-8 strict lint passed`.

## 2. Panel RTL regression

```sh
sh system/mark_8/scripts/run_sim.sh
```

Self-checking `tb/tb_panel.sv`, expected output: `MARK-8 PANEL TESTS PASSED`.
Directed checks:

- **Manual control:** LAH/LAL load the HI/LO latches; DEPOSIT writes memory and
  increments the 14-bit address; EXAMINE increments without writing; both are
  ignored unless JAM is set and RUN is clear.
- **Memory decode:** the top word of board 4 (`0FFF`) is writable and
  unmapped `1000` reads 0.
- **I/O:** `INP 0` then `OUT 8` (Mark-8 display port 0) latches the input value
  on the panel output LEDs; the CPU reports output port 8 and the last output
  data. An undecoded `OUT 16` leaves latch A unchanged and is not recorded as a
  latch write.
- **Step request:** a SINGLE STEP press while the CPU is STOPPED does not leave
  a pending request behind.
- **Interrupt:** a HALTed program is restarted by an interrupt whose
  instruction byte (from the switch register) is `RST 0`; exactly one
  interrupt cycle is entered and the new input value reaches the output latch.
- **Single step:** each press advances exactly one 8008 machine cycle.
- **Real program loop:** a counter program driving output port 0 executes more
  than ten instructions and stays in the `JMP 0` loop in low memory.

## 3. Synthesis

```sh
sh system/mark_8/scripts/run_synth.sh
```

Yosys `synth -top mark8` must complete without error. Expected output:
`Mark-8 synthesis passed`. This proves the RTL is synthesizable; it is not a
timing or area sign-off.

## 4. Host panel build and backend

```sh
sh system/mark_8/scripts/build_panel.sh
python3 system/mark_8/scripts/test_backend.py
```

`build_panel.sh` builds the Verilator executable used by the web server.
`test_backend.py` starts `host/server.py` on a free loopback port and drives
the public JSON API: manual address load and DEPOSIT/EXAMINE with increment,
program load, INP 0 -> OUT 8 -> HLT, and interrupt restart from HALT.
Expected output: `MARK-8 BACKEND TESTS PASSED`.

## 5. Full flow

```sh
sh system/mark_8/scripts/run_all.sh
```

Runs sections 1-4 in order and ends with `Mark-8 complete flow passed`.

## 6. Manual browser check

```sh
sh system/mark_8/scripts/run_system.sh
```

Open `http://127.0.0.1:8080/`, then:

1. Load the counter program (`COUNTER` button) and press RUN: output port 0
   LEDs change continuously.
2. Press PAUSE, switch to JAM/SINGLE STEP, set an address with LAH/LAL,
   DEPOSIT a byte, EXAMINE it back in the memory window.
3. Press SINGLE STEP repeatedly and confirm the cycle counter advances by one
   machine cycle per press.

## Boundaries

- No formal proof is provided for this milestone; the RTL is covered by the
  directed regression above.
- The 8008 CPU itself is verified by its own design regression; this system
  only checks its integration.
- No waveform capture is implemented; the panel shows live LED and register
  state instead.
