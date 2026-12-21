# Pac-Man system verification

The web cabinet runs the Z80 RTL and functional board model in Verilator
with the four checked Midway program ROMs supplied through the ROM submodule. The
browser exposes color RAM and board counters, and the embedded Surfer viewer
loads traces captured by the live simulator. See the [system README](../README.md)
for the exact launch and capture procedure.

## Bring-up checks

The tool image was `hevangel/ai-hw-engineer:latest`, image ID
`6735df16a121`, with Verilator 5.054.

| Check | Result |
|---|---|
| `sh system/pac_man/scripts/run_system.sh` | ROM checks passed, Verilator built the simulator, and the cabinet served the live interface on localhost port 8810. |
| `docker exec pacman-web-capture python3 system/pac_man/scripts/test_backend.py` | Passed. Verified ROM execution, updated video RAM, no watchdog reset during the test, raw input handling, pause, request validation, and two distinct FST captures. |
| Browser capture | Chrome loaded the cabinet and embedded Surfer with real Z80 signals. [Screenshot](../assets/web-interface-waveform.jpg) |
| `sh system/pac_man/scripts/run_lint.sh` | Passed with `-Wall` and waivers scoped to unused declarations in the shared Z80. |
| `sh system/pac_man/scripts/run_synth.sh` | Passed with Yosys 0.71. ABC mapped the control and datapath, `check -assert` passed, and both external memory instances were retained. |
| `sh system/pac_man/scripts/run_all.sh` | Lint passed. The board testbench stopped at its early interrupt-count assertion with one acknowledgement at frame 58. The live browser run observed recurring interrupts after that point. Gameplay and independent-oracle agreement remain pending. |

The display is a diagnostic color-RAM preview. Rendering the original
character graphics and sprites and playing sound in the browser remain
outside the evidence from this run. The model counts implementation steps
and does not establish original Z80 T-state timing.
