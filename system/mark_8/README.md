# Mark-8

Functional SystemVerilog reconstruction of the 1974 Mark-8 "Personal
Minicomputer": an Intel 8008 CPU with the Mark-8 address/manual-control,
memory, input multiplexer, output-latch and LED display boards, plus a browser
front panel. The CPU is the repository's tested
[Intel 8008](../../design/intel_mcs8/intel_8008/README.md) design, used
unmodified; the Mark-8 board logic is implemented in
[`src/mark8.sv`](src/mark8.sv).

The Mark-8 was introduced in the July 1974 issue of *Radio-Electronics* by
Jonathan A. Titus. It is one of the earliest hobbyist personal computers,
announced about six months before the Altair 8800, and was sold as construction
documentation and circuit boards rather than an assembled machine. Sources:
the [July 1974 article](https://www.worldradiohistory.com/Archive-Radio-Electronics/70s/1974/Radio-Electronics-1974-07.pdf),
the construction booklet ([8008chron](https://www.8008chron.com/mark8.pdf),
[bytecollector](https://bytecollector.com/m8_docs.htm)) and Titus's
[own account](https://www.jameco.com/Jameco/workshop/MyStory/mark8-designer.html).

Implemented: 14-bit address latches with LAH/LAL/DEPOSIT/EXAMINE and
auto-increment, 4 KiB of memory (four fully populated 1 KiB boards),
two input ports, seven output latches, the switch-register interrupt
instruction port, RUN/SINGLE STEP, and the 32-LED HI/LO/memory/output readout.
The 4 MHz crystal and two-phase 500 kHz clock generation are abstracted to the
documented 500 kHz CPU phase clock.

## Web interface and waveform

![Mark-8 web front panel with LEDs and switches](assets/web-interface.jpg)

**No waveform is shown.** This milestone implements the browser front panel
only: LED readout, switch register, manual controls, memory window and program
loader. The screenshot is a real browser capture of the running panel
with the counter program (`INB; LAB; OUT 8; JMP 0`) loaded and running, so the
output-port LEDs are changing; it was captured through the Chrome DevTools
Protocol at a 1400x1600 viewport.

To reproduce, start the panel (below) and open `http://127.0.0.1:8080/`, press
**COUNTER**, then **RUN**. The browser JavaScript only renders state and sends
switch/button events; all CPU, memory, latch and interrupt behavior lives in the
RTL simulation.

## Run

From the repository root, using the project tool image:

```sh
docker run --rm -p 127.0.0.1:8080:8080 -v "$PWD:/work" -w /work \
    ai-hw-engineer:latest sh system/mark_8/scripts/run_system.sh
```

Then open `http://127.0.0.1:8080/`. The script builds the Verilator panel
simulator and serves the static panel plus its JSON API. No firmware or
external files are required.

On Windows (PowerShell) the same command is:

```powershell
docker run --rm -p 127.0.0.1:8080:8080 -v "${PWD}:/work" -w /work `
    ai-hw-engineer:latest sh system/mark_8/scripts/run_system.sh
```

## Verification and boundaries

Run the complete flow with `sh system/mark_8/scripts/run_all.sh` inside the tool
image. It performs strict Verilator lint, the self-checking panel regression
(`tb/tb_panel.sv`), Yosys synthesis, the panel host build and an HTTP backend
test; all pass. The 8008 CPU is verified by its own design regression.

Known limits: no waveform capture, no analog clock generation or TTL timing,
no keyboard/TV Typewriter peripherals, no physical hardware validation, and
memory above 4 KiB is not implemented. Panel switch types and exact board base
addresses are inferred and listed in the specification's assumption ledger.

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Final report](report/final_report.md)
- [Reference sources](spec/reference/README.md)
