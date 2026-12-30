# Operating the early computer studies

The [Zuse Z3](../../zuse_z3/) runs a polynomial from Rojas’s 1997 reconstruction. Start with [Manchester Baby](../../manchester_baby/), [EDSAC](../../edsac/), [Whirlwind](../../whirlwind_i/) or [IBM 650](../../ibm_650/). Each uses a historical listing or a documented adaptation. The [TX-0](../../tx_0/) boots a manual routine and the [IBM 7090](../../ibm_7090/) runs a manual loop. The [IBM 1401](../../ibm_1401/) lists editable cards and the [TX-2](../../tx_2/) prints a simulator example. The [Atlas](../../ferranti_atlas/) runs the Chilton B-line loop with optional page transfers for data. [TRADIC](../../tradic/) uses a teaching plugboard with the Phase One storage organization. [ENIAC](../../eniac/) runs the two-card accumulator test, 85 multiplier cards in one continuous run, 104-row function table scan and eight-card transmitter test from the 1946 operating manual. The printer couples five-digit groups to punch an 80-column card. All three tables have independently editable A and B banks. The fractional divider and square rooter use operator-supplied examples. Other studies use teaching exercises. The [system index](../../README.md#early-computers-under-development) links all 23.

## Run locally

Install Python 3.10 or later and Icarus Verilog 12 with both `iverilog` and `vvp` on PATH. From the hardware repository root run

```sh
python3 system/whirlwind_i/host/server.py --port 8080
```

Open [the local panel](http://127.0.0.1:8080/) and choose Tutorial. One process serves one machine. Browser tabs on that port share its memory and switches. Stop the server with Ctrl+C.

## Where the state lives

Each system has its own `src/system_top.sv`. Compile one at a time with this directory on the include path. [ports.svh](ports.svh) declares a maintenance bus wide enough for Harvard’s 23 decimal digits. [tb_top.sv](tb_top.sv) translates commands to clock edges. RESET clears the store with deposits and pulses reset. The host then deposits the machine’s hexadecimal image. PUT writes one word and WINDOW samples up to the first 128 locations. GET reads an individual location beyond that window. The program and register updates run in RTL. Display persistence, paper decoding and the last 16 trace samples live in [panel.py](panel.py).

The [shared host](../sim_host.py) handles pacing and HTTP controls. Each RUN batch returns the order number before each edge, then the display bus and stop bit after it. The trace is an instruction or transport trace, without FST export. Timing uses logical steps. Reset and maintenance cycles are excluded. The panels show selected instruments, with modern controls and a shared memory inspector. They do not reproduce cabinet dimensions or physical switch layouts.

## Reproduce the checks

```sh
python3 system/_shared/early/test_panel.py
python3 system/_shared/early/test_panel.py manchester_baby --long
python3 system/_shared/early/test_panel.py --capture
system/_shared/early/check_rtl.sh
```

The capture command uses Python Playwright and Chromium. It updates the JPEGs in each system after a real run. Pass one or more folder names to narrow either script. The hardware check requires Verilator and Yosys. For the Python distributions use `VERILATOR=verilator-cli YOSYS=yowasp-yosys system/_shared/early/check_rtl.sh`. It stops before fine mapping to preserve large memories.

Primary manual comparisons, complete peripheral implementations, and historical timing validation remain open. The per-system specifications list instruction and encoding restrictions. These demonstrations do not establish complete software compatibility.
