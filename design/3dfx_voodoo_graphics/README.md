# 3dfx Voodoo Graphics (SST-1)

The original [1996 SST-1](https://fabiensanglard.net/3dfx_sst1/) brought
hardware-accelerated texture filtering and depth-buffered rendering to PC
games through a dedicated PCI card. It used separate framebuffer and
texture chips alongside an existing VGA adapter.

[Issue #505](https://github.com/hevangel/ai_hw_engineer/issues/505) tracks
the card. This synthesizable model targets the 4 MiB Diamond Monster 3D
Rev A with 2 MiB per chip. The [verification report](report/final_report.md)
records the digital checks, one reference discrepancy and physical limits.

| Chip | Scope |
| --- | --- |
| [Frame Buffer Interface (FBI)](fbi/) | Interpolated triangles, depth and alpha, blending, fog and dithering |
| [Texture Mapping Unit (TMU)](tmu/) | Perspective division, mip chains, point and bilinear texture sampling |

The [PCI target](src/sst1_pci.sv) wraps the [card core](src/sst1_card.sv).
Use the [board top](src/sst1_board.sv) for digital PCI, two external EDO
banks and scanout. For faster simulation, connect transaction-level RAM
models to the PCI target and provide a separate scanout read port.
Both tops need a pixel clock enable. The [digital contract](spec/spec.md) describes
the ports and source references. The VGA routing signal selects an external
switch. The analog signal path and physical board remain unverified.

## Reproduce

Use Verilator 5, make, C++, Yosys, SBY and Z3 on PATH. Run
`./scripts/run_all.sh` here for both chips and the combined card, or
`./scripts/run_sim.sh` for just the PCI test. Output goes to ignored work
directories. Set `GLIDE_SST1` as in the [FBI instructions](fbi/README.md)
to add vendor clip and clear calls. The basic run is offline.

The [synthesis script](scripts/run_synth.sh) maps the complete board to
generic four-input LUTs and flip-flops. It saves `work/sst1_board.json`,
reloads it into an empty Yosys design and checks the hierarchy and wiring.
The JSON netlist has no target FPGA, pin constraints or timing closure.
Run the script by itself to regenerate just the netlist.

See the [implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md),
[formal checks](plans/formal_plan.md) and [results](report/final_report.md)
for coverage and limitations.

## Software workloads

The tests below read local files. They do not install software, fetch assets
or modify the source checkouts. Use absolute paths. All generated C, binary
traces and comparison frames stay under ignored `work/`.

For GLQuake, set `GLIDE_SST1` to the [Glide SST-1 directory](https://github.com/sezero/glide/tree/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1)
and `QUAKE_DRAW` to id Software's [gl_draw.c](https://github.com/id-Software/Quake/blob/bf4ac424ce754894ac8f1dae6a3981954bc9852d/WinQuake/gl_draw.c).
Run `./scripts/run_sim.sh`. The [generator](tb/quake.py) checks both digests,
then compiles Draw_Fill, Draw_Pic and Draw_FadeScreen with Glide's
`_trisetup`. It adapts two pointer casts for LP64. The [small GL adapter](tb/quake_adapter.c.in)
handles just the required calls, splits each quad and uses a synthetic
palette and texture. No game data, MiniGL binary or complete engine is used.

For an independent DOSBox Pure comparison use Linux x86-64, Git, tar,
Python 3, make and C++. Supply the [Tomb Raider 3dfx demo](https://tombraiders.net/stella/downloads.html)
archive `tr1_3dfx_demo.zip` and a [DOSBox Pure checkout](https://github.com/libretro/dosbox-pure/tree/e39497e7c2a32c67c26e6598dd14f6d58c384bfd).
Use a trusted checkout and demo. This runs the demo under emulation.

```sh
export DOSBOX_PURE=/absolute/path/to/dosbox-pure
export TOMB_DEMO=/absolute/path/to/tr1_3dfx_demo.zip
./scripts/capture_demo.sh
# Substitute the capture path printed by that script.
TOMB_TRACE=/absolute/path/to/work/capture.XXXXXX/game LAST_SWAP=68 ./scripts/run_sim.sh
```

[Capture](tb/capture.py) checks the demo and emulator source, adds MMIO and
frame observers to an isolated source tree, and [runs the demo headlessly](tb/dosbox_host.cpp).
The first 60 swaps are initialization. The default LAST_SWAP is 60, the
first comparison. Use 68 for all nine startup comparisons. The test rejects
truncation, empty frames, unexpected startup counts or any RGB565 difference.

For the complete regression, supply the two source paths above and
the capture directory printed by the capture script.

```sh
export GLIDE_SST1=/absolute/path/to/glide/glide2x/sst1
export QUAKE_DRAW=/absolute/path/to/Quake/WinQuake/gl_draw.c
capture=/absolute/path/to/work/capture.XXXXXX
TOMB_TRACE="$capture/game" LAST_SWAP=68 ./scripts/run_all.sh
./scripts/run_live.sh "$capture"
./scripts/run_title.sh "$capture"
```

## Board target

The [external pin wrapper](src/sst1_board.sv) targets the photographed
1997 Diamond Monster 3D Rev A with the original SST-1 architecture.
It has two 64-bit EDO interfaces and fetches display data from the same
bank used by the FBI. Run `./scripts/run_board.sh` for the pin simulation.
Use the [board reference and assumptions](spec/spec.md) before wiring
a physical implementation. The software tests use the faster PCI top.

### Live PCI test

After capture, run the printed `./scripts/run_live.sh /absolute/path/to/work/capture.XXXXXX`
command with the capture directory that contains `core/` and `game/`.
The Linux harness links Verilator with that DOSBox Pure build. Weak hooks
stay inactive during ordinary capture. During the live test they redirect
guest MMIO reads to the PCI target and mirror writes to both renderers.
Each comparison checks the newly displayed RTL surface against the
software renderer's buffer at the same swap. The host supplies the BAR
and memory enable. The guest controls the SST-1 init and clock registers.

### Tomb Raider title test

[run_title.sh](scripts/run_title.sh) runs a second capture with one explicit
change to the reference. The pinned DOSBox Pure drops column 639 of the
title image. The second run uses MAME's exclusive right limit. The script
requires byte-identical MMIO writes for the replayed clear and title draw,
and checks that the two reference images differ on exactly that column.
It then compares every RTL pixel at swaps 136 and 137 against the second
capture. The harness initializes the board and restores fbiInit3 before
playing the commands after swap 135. This test skips the intervening intro.

For the original clipping diagnostic, run
`TOMB_TRACE="$capture/game" LAST_SWAP=137 ./scripts/run_sim.sh`.
Expect a nonzero exit with 480 mismatches, all at the right edge.
The [results](report/final_report.md) explain why both references are kept.
