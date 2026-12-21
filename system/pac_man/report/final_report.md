# Pac-Man system verification

The web cabinet runs the Z80 RTL and functional board model in Verilator
with the four checked Midway program ROMs supplied in a local ZIP. The
browser exposes color RAM and board counters, and the embedded Surfer viewer
loads traces captured by the live simulator. See the [system README](../README.md)
for the exact launch and capture procedure.

## Bring-up checks

The tool image was `hevangel/ai-hw-engineer:latest`, image ID
`6735df16a121`, with Verilator 5.054.

| Check | Result |
|---|---|
| `sh system/pac_man/scripts/run_system.sh /rom/puckman.zip` | ROM checks passed, Verilator built the simulator, and the cabinet served the live interface on localhost port 8810. |
| `docker exec pacman-web-capture python3 system/pac_man/scripts/test_backend.py` | Passed. Verified ROM execution, updated video RAM, no watchdog reset during the test, raw input handling, pause, request validation, and two distinct FST captures. |
| Browser capture | Chrome loaded the cabinet and embedded Surfer with real Z80 signals. [Screenshot](../assets/web-interface-waveform.jpg) |
| `sh system/pac_man/scripts/run_lint.sh` | Failed on RTL warnings, including video-path width and inferred-latch diagnostics. The browser build reports warnings in `work/build.log` and allows the simulation to run. |
| `sh system/pac_man/scripts/run_synth.sh` | Yosys stopped at the unpacked `sprite_y` array connection in the board top. |
| Full verification | Board testbench, gameplay, and independent-oracle agreement remain pending. The existing software harness still uses provisional credit and score addresses. |

The display is a diagnostic color-RAM preview. Rendering the original
character graphics and sprites and playing sound in the browser remain
outside the evidence from this run. The model counts implementation steps
and does not establish original Z80 T-state timing.
