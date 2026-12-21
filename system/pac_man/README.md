# Pac-Man (Namco/Midway, 1980)

Namco introduced Pac-Man in 1980. Toru Iwatani's maze-chase game ran on a
Zilog Z80, with separate video and color RAM, sprite hardware, cabinet
inputs, and Namco's three-channel wavetable sound generator.
[Board history and hardware reference](https://www.lomont.org/software/games/pacman/PacmanEmulation.pdf)

This system connects the repository's Z80 RTL to a functional model of the
arcade board. The simulator loads a user-supplied copy of the original
Midway program ROMs, verified against the
[MAME Pac-Man ROM manifest](https://github.com/mamedev/mame/blob/master/src/mame/pacman/pacman.cpp).

## Web interface and waveform

[![Pac-Man browser cabinet with its live color-RAM preview and Z80 bus waveform](./assets/web-interface-waveform.jpg)](./assets/web-interface-waveform.jpg)

The browser shows the board paused after the original program has
initialized video RAM and begun servicing recurring interrupts. The capture
was taken around frame 405 and the cabinet was paused at frame 410, with 285
interrupt acknowledgements and zero watchdog resets. The colored blocks
show color RAM values with a diagnostic palette. The cabinet
currently lacks character graphics, sprite compositing, and audio playback.

The embedded Surfer viewer shows part of a 4,096-step FST capture, including
the clock, Z80 program counter and address bus, bus request and write strobes,
and instruction retirement. The trace uses simulation steps with two
timestamp units per clock.

To reproduce, launch the cabinet, click **RUN / STOP**, and let the frame
counter reach about 400. Click **CAPTURE WAVEFORM** while the simulation is
running, then click **RUN / STOP** to pause the cabinet. Zoom in on the
waveform to see individual bus transfers, or use **Download FST** to open the
same trace in a standalone viewer.

## Run

From the application checkout, initialize the ROM submodule and fetch its
Git LFS objects. The submodule points to the local Gogs artifact repository,
which also stores a prebuilt Linux x86-64 cabinet.

```sh
git submodule update --init rom
git -C rom lfs pull
```

The loader checks size, CRC-32, and SHA-1 for each of the four Midway
program ROMs. To use a different archive from hardware you own or a licensed
source, mount it inside the container and pass its path to the launcher.

Run from the repository root with the project's tool image.

```sh
docker run --rm --name pacman -p 127.0.0.1:8810:8810 \
  --mount "type=bind,source=$PWD,target=/work" \
  -w /work hevangel/ai-hw-engineer:latest \
  sh system/pac_man/scripts/run_system.sh
```

Open <http://127.0.0.1:8810/>. The cabinet starts paused. The on-screen
controls send coin, start, and four-way joystick input to the simulator.
Staged ROM data and captures stay in the ignored `system/pac_man/work/` directory.

## Verification and boundaries

The browser launch and `scripts/test_backend.py` passed with the verified
ROM archive. The backend check exercises power-on startup, run and pause,
video RAM, input values, invalid requests, and repeatable FST capture.
Verilator lint and Yosys synthesis pass via `scripts/run_lint.sh` and
`scripts/run_synth.sh`. Lint uses source-scoped waivers for unused constants
and signals in the shared Z80. Synthesis maps the board, CPU, video
pipeline, and sound logic while retaining external memory interfaces.
Gameplay and independent-oracle agreement remain unverified.

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
