# Micral N virtual system

R2E introduced the Intel 8008-based Micral N in **1973**. Its modular Pluribus design supported configurable memory and I/O cards; the optional front console was intended for development and service. This reconstruction wires the repository's 8008 CPU into a 16 KiB system memory, I/O input groups and output latches, a redesigned browser front console with embedded FST/Surfer waveform capture, and terminal CLI and TUI front ends — and it runs the machine's original firmware: the [boot EPROM and MIC-01 monitor ROM](spec/reference/micral_rom_recovery.md) recovered during the MO5/hxc2001 restoration, hash-verified against the published checksums.

## Original ROM: booting the MIC-01 monitor

`scripts/prepare_rom_image.py` composes the boot EPROM (256 bytes at page 0) and the monitor (2 KiB at 0x3800–0x3FFF) into `build/micral_rom.hex`. Start the panel with `MICRAL_ROM=monitor` (or `MICRAL_IMAGE` pointing at `build/micral_rom.hex`), from the repository root in the project tool image:

```sh
docker run --rm -p 127.0.0.1:8082:8080 -v "$PWD:/work" -w /work \
  -e MICRAL_ROM=monitor \
  ai-hw-engineer:latest sh system/micral_n/scripts/run_system.sh
```

The monitor is entered exactly as the January 1974 manual prescribes (section II.3.1): switch SUB on, set the data switches to `44`, press **AV / STEP** in CYCLE mode, repeat with `30` and `3B`, switch SUB off, and press **AUTO** (or click **Boot MIC-01 (44 30 3B)** in the web teletype card, or run `boot-monitor` in the CLI / `:boot` in the TUI). The substituted bytes are `JMP $3B30`, the monitor's initial entry. The monitor then announces itself on the [ASR-33 teletype](#asr-33-teletype) section: a CR LF SP prompt line, echoed command letters followed by `: `, `?` for unknown commands, and the `M` memory-display command. The boot EPROM itself is a floppy-disk loader; with the disk system unmodeled it halts, which is why the manual's panel procedure is the documented way in.

`tb/tb_monitor.sv` verifies this end to end at the RTL level (ROM checksums are implicit: any ROM byte change breaks the expected teletype sequence), and `scripts/test_backend.py` repeats it over HTTP.

## Web interface and waveform

![Micral N web console and bottom Surfer waveform viewer after running the MO5 I/O demo](assets/web-interface-waveform.jpg)

Live RTL console paused after toggling Input Group 5 bit **D7**, running **AUTO** on the MO5 I/O demonstration (output Port 23 updated to `23`), and capturing 512 RTL cycles (`Capture #2`, from cycle `26912`) into the full-width collapsible **Waveform Viewer** at the bottom of the app.

The web UI models R2E's 1973 brushed-aluminum and dark charcoal Visualization Console:
- **Address (`S13–S0`)** split into Page (`S13–S8`) and Byte (`S7–S0`) jewel lamps, **Input / Data (`D7–D0`)** lamps, and **Bus Cycle** indicators (`READ`, `WRITE`, `I/O IN`, `I/O OUT`, `STOP`).
- **Tactile Control Deck**: `AUTO`, `P / P`, `AV / STEP` (`INS` / `CYCLE`), `INIT`, `ADDRESS TRAP` (with `=PC`), `SUBSTITUTION` switches, and `INPUT GROUP 5` switches.
- **3-Column Workbench**: Processor & 24-channel Output Coupler (`8–31`), Memory Inspector (`MEMORY AT PC`, `RAM`/`MEM` peek via `/api/memory`, and `POKE`), and the ASR-33 Teletype (`11100/SC`) with `Boot MIC-01` helper.
- **Bottom Waveform Viewer**: Full-width collapsible `<details>` bar persisted in `localStorage`. Clicking **Capture** records 1–65,536 RTL cycles via Verilator FST (`--trace-fst --trace-depth 2`), serves `/waveform.fst`, and loads the selected signal preset (`CPU & Bus`, `Front Panel`, or `ASR-33 & Pile`) into the embedded self-hosted Surfer viewer.

## CLI and TUI terminal modes

Both [host/panel_cli.py](host/panel_cli.py) and [host/panel_tui.py](host/panel_tui.py) use only the Python 3 standard library and can connect either to a running HTTP server (`--url http://127.0.0.1:8082`) or directly to the compiled `Vmicral_n` simulator over stdin/stdout (`--simulator ... --image ...`):

```sh
# Launch simulator + interactive full-screen TUI or REPL directly in Docker
docker run --rm -it -v "$PWD:/work" -w /work \
  -e MICRAL_UI=tui ai-hw-engineer:latest sh system/micral_n/scripts/run_system.sh

docker run --rm -it -v "$PWD:/work" -w /work \
  -e MICRAL_UI=cli -e MICRAL_ROM=monitor ai-hw-engineer:latest \
  sh system/micral_n/scripts/run_system.sh
```

Attach one-shot CLI commands or the TUI to a running instance (or directly to `build/obj_dir/Vmicral_n`):

```sh
python3 system/micral_n/host/panel_cli.py --url http://127.0.0.1:8082 status
python3 system/micral_n/host/panel_cli.py --url http://127.0.0.1:8082 input 80
python3 system/micral_n/host/panel_cli.py --url http://127.0.0.1:8082 run 2000
python3 system/micral_n/host/panel_cli.py --url http://127.0.0.1:8082 capture 512
python3 system/micral_n/host/panel_cli.py --url http://127.0.0.1:8082 boot-monitor
python3 system/micral_n/host/panel_cli.py --url http://127.0.0.1:8082 tty "Z" --cr --wait-cycles 1200
python3 system/micral_n/host/panel_tui.py --url http://127.0.0.1:8082
```

In the TUI: `a` starts AUTO, `p`/`Space` pauses, `s` steps an instruction, `c` steps a cycle, `R` pulses INIT, `0`–`7` toggle Input Group 5 bits, `S` toggles SUB, `T` toggles TRAP, `w` captures 512 cycles to FST, `t` enters ASR-33 typing mode (`Esc` exits), `:` opens the command line (`boot`, `in 80`, `poke 1000 5a`, `capture 512`), `?` toggles help, and `Q` quits.

## ASR-33 teletype

The panel's teletype section models the 11100/SC async card on input group 0 (manual II.2.4–II.2.5): typed characters enter the receiver FIFO the monitor reads with `INP 0`, and monitor output is printed with the parity bit stripped for display. Bit-level 110-baud timing is not modeled; the monitor's software parity survives on the wire (its CR prints as `0x8D`). The Pile card — the hardware LIFO the monitor uses for subroutine state — is modeled as well.

## Execution model

The browser poll (or TUI poll) drives AUTO execution while open: each `/api/state` poll runs at most 1200 simulated cycles, so AUTO speed follows the poll rate and execution pauses when no client polls. Headless and CLI workflows can also step deterministically with `BURST` (`panel_cli.py run <cycles>`) or drive `Vmicral_n` directly over its private stdin/stdout pipe.

## Run

From the repository root, using the project's tool image:

```sh
docker run --rm -p 127.0.0.1:8082:8080 -v "$PWD:/work" -w /work \
  ai-hw-engineer:latest sh system/micral_n/scripts/run_system.sh
```

Open <http://localhost:8082/>. The default image is the MO5 I/O exercise: toggle input bit **D7** on the panel, then press **AUTO**; output Port 23 updates as the simulated CPU executes. **P / P** pauses, **AV / STEP** advances an instruction or cycle, **TRAP** stops at a chosen PC, **SUB** supplies the data-switch byte in place of memory reads, and **INIT** resets the CPU. The server binds to loopback by default (`MICRAL_HOST=127.0.0.1`, overridden to `0.0.0.0` inside `run_system.sh` web mode for Docker `-p` forwarding).

Run the automated tests with `sh system/micral_n/scripts/run_all.sh` in the same image: lint, the two MO5 regressions, the front-panel RTL semantics test, the monitor ROM regression, the HTTP/FST backend test, and the CLI/TUI unit tests.

## References

- [R2E Micral N User Manual, January 1974 (searchable Markdown extraction)](spec/reference/MICRAL_N_Users_Manual_Jan74.md), [original PDF scan](../../references/MICRAL_N_Users_Manual_Jan74.pdf), and [source OCR text](../../references/MICRAL_N_Users_Manual_Jan74_ocr.txt). Sources: [PDF archive](https://www.mirrorservice.org/sites/www.bitsavers.org/pdf/r2e/MICRAL_N_Users_Manual_Jan74.pdf); [OCR archive](https://archive.org/download/bitsavers_r2eMICRALN_19057147/MICRAL_N_Users_Manual_Jan74_djvu.txt).
- [Intel 8008 manual and Markdown transcription](../../design/intel_mcs8/intel_8008/README.md).
- [Recovered original ROMs](spec/reference/micral_rom_recovery.md): provenance, checksums, memory map, and the verification performed here. Sources: the [hxc2001 restoration](https://hxc2001.pages-perso.free.fr/micral-n/index.html) and the [MO5 association's ROM analysis](https://mo5.com/site/lecture-et-sauvegarde-des-roms-du-micral-n/).
- [MO5's Micral N I/O exercise source](spec/reference/mo5_input_output.asm) and [binary](src/rom/mo5_input_output.bin) from [MO5's virtual Micral N project](https://github.com/Asso-MO5/virtual_micral_n/tree/main/data). The default image is a modern demonstration; the original monitor is included alongside it.

See the [system specification](spec/spec.md), [implementation plan](plans/implementation_plan.md), and [test report](report/final_report.md) for the exact modeled behavior and limitations.
