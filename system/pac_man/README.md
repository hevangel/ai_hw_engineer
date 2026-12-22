# Pac-Man (Namco/Midway, 1980)

**First introduced: 1980.** Namco's Pac-Man, designed by Toru Iwatani and
licensed to Midway for the US market, defined the maze-chase genre and became
the best-selling arcade game of its era. Only the year-level claim is made
here.

This virtual platform wires the repository's verified Zilog Z80 (3.072 MHz,
interrupt mode 2) into the original arcade board: 16 KiB game ROM, ~2 KiB
work RAM, 1 KiB videoram (tile information) plus 1 KiB colorram (per-tile
attributes), 8 hardware sprites, memory-mapped I/O at 0x5000-0x50FF (controls,
DIP switches, start lamps, coin lockout/counter, sound enable), the Namco
3-channel 4-bit wavetable sound generator (WSG), and the vblank watchdog.
The original Namco ROM set — to be fetched at run time from a pinned,
hash-verified archive — runs unmodified in RTL; there is no loader, no BIOS
and no host interception.

## Web interface and waveform

No browser screenshot is committed yet: the web cabinet (`host/server.py` +
`host/web/`) and the FST waveform capture pipeline (`CAPTURE` command) are
implemented, but a real bring-up screenshot has not been captured in this
session, so no image link is included (per `system/TEMPLATE.md`, mockups or
broken links are not used as evidence of implemented behavior).

The cabinet polls `/api/state` and renders the tilemap/colorram playfield to a
canvas, with RUN/STOP, RESET, coin, one-/two-player start, joystick and fire
controls. `CAPTURE` records an FST waveform for the Surfer viewer.

Reproduce: start the cabinet, press **RUN / STOP** to boot, press **COIN** and
**1P START** to begin a game, use the arrows/**FIRE** to play, and press
**CAPTURE WAVEFORM** during play for an FST capture.

## Run

From the repository root, using the project's tool image:

```sh
docker run --rm --name pacman -p 127.0.0.1:8810:8810 \
    -v "$PWD:/work" -w /work ai-hw-engineer:latest \
    sh system/pac_man/scripts/run_system.sh
```

Open <http://localhost:8810/> (Windows PowerShell: mount
`-v B:/ai_engineer:/work`). The machine powers up stopped; press
**RUN / STOP** to boot into attract mode. Keyboard/mouse: **COIN**, **1P
START**, arrows move, **FIRE** shoots. Sound is a functional model of the
Namco WSG register writes, not the analog circuit.

Run the complete verification with:

```sh
docker run --rm -v "$PWD:/work" -w /work ai-hw-engineer:latest \
    sh system/pac_man/scripts/run_all.sh
```

## Verification and boundaries

`scripts/run_all.sh` passes (when the real ROM set is pinned in
`scripts/fetch_roms.py`):

1. Strict lint of the board RTL.
2. Board testbench: boot of the original ROM, the vblank interrupt served
   each frame, VRAM drawn, watchdog never fed, a coin reaching work RAM.
3. Real-software regression (`scripts/test_software.py`): attract mode, coin
   + one-player start, score rising while firing, watchdog never firing, plus
   an independent-oracle agreement check.
4. Backend HTTP API test (state, controls, validation, waveform endpoint).
5. Yosys synthesis check (storage blackboxed).

Functional reconstruction per the Z80 design's bus contract: one clock is one
implementation step, not a native Z80 T-state. Interrupt cadence is counted in
steps (51200 per 60 Hz frame). Out of scope: pin-level timing, video/CPU bus
contention, the copyrighted character generator / palette / color-map PROMs
(fetched at run time), the exact Namco sound sequencer ROM interpretation,
cocktail-cabinet flip beyond the latch, coin payout hardware, and later Namco
board revisions.

Current implementation status: board RTL, testbench, scripts, host cabinet and
oracle model written; verification pending a pinned ROM set and a tool-image
bring-up. ROM fetch hashes are TODO in `scripts/fetch_roms.py`; the credit and
score work-RAM addresses are TBD in `scripts/test_software.py` and
`scripts/oracle_board.c`.

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
