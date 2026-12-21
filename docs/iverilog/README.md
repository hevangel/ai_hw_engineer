# Icarus Verilog for board simulation

The Apple II physical-package model uses **Icarus 13.0**, built from the pinned
[upstream release](https://github.com/steveicarus/iverilog/releases/tag/v13_0), as an independent four-state simulator and VPI host.
The [root image](../../Dockerfile) installs Icarus. The optional
[Apple II image](../../system/apple_ii/Dockerfile) runs the Icarus probes at
build time.

```sh
docker build -t ai-hw-engineer .
docker build -f system/apple_ii/Dockerfile -t ai-hw-engineer-apple-ii .
docker run --rm -v "$PWD:/work" -w /work/system/apple_ii ai-hw-engineer-apple-ii sh scripts/run_all.sh
```

## Compilation and simulation

```sh
iverilog -g2012 -s tb_top -o work/test.vvp src/*.sv tb/tb_top.sv
vvp work/test.vvp
```

`-g2012` enables the SystemVerilog constructs supported by this installed
release. `-s` chooses the root; use it so uninstantiated package files do not
become roots. `-o` selects the generated vvp program. Four-state nets retain
X and Z; use case equality for bus checks. Successful process exit alone is
insufficient: require the test's success marker and add an explicit timeout.

Official references: [compiler flags](https://steveicarus.github.io/iverilog/usage/command_line_flags.html),
[VPI](https://steveicarus.github.io/iverilog/usage/vpi.html),
[vvp flags](https://steveicarus.github.io/iverilog/usage/vvp_flags.html).
The live upstream docs may describe newer releases; verify features against
the installed `iverilog -V` output.

## VPI adapter

```sh
cc -std=c11 -shared -fPIC -O2 -I/usr/include/iverilog -Iwork/reference \
    board/cpu_reference.c work/reference/netlist_sim_initialized.c -o work/cpu_reference.vpi
vvp -Mwork -mcpu_reference work/boot.vvp
```

The root image builds the upstream helper with the simulator and installs the
VPI headers in `/usr/include/iverilog`. The Apple II build runs
`eda_tools/check_eda_tools.py --tools icarus` to exercise the C and C++ helper
builds, direct C build, VPI module loading, four-state simulation, and expected
fatal exit.

Real-valued analog package models are simulation-only. Icarus emits warnings
about synthesizing real assignments in `always_comb`; do not treat these as
claims that the analog models are synthesizable. Use explicit edge events
for package clock/control models; mixed edge/level `always_ff` sensitivity
caused a compiler assertion in the installed release.

The fetcher derives netlist_sim_initialized.c from the unchanged, hash-checked original solver by zero-initializing its state allocation. See the [dependency ledger](../../system/apple_ii/board/DEPENDENCIES.md#explicit-solver-allocation-fix). Run sh scripts/run_reference_smoke.sh from system/apple_ii before longer VPI firmware tests.

## Confirmed source-level diagnosis

The [root-cause investigation](vpi-prefix-map-root-cause.md) traced the malformed flag to Debian’s `filter-out_iverilog-vpi_flags.patch`, inherited by Ubuntu. Its greedy expression consumes across argument boundaries into a later debug-map path. A hash-pinned source experiment proves that upstream helper generation works, Debian’s patch breaks both C/C++ builds, and a token-based make filter repairs both while preserving other flags. A corrected source patch and reproducible six-case experiment are included; the older Ubuntu image applied a binary-package workaround.

## Qualified baseline

Icarus ships in the [root image](../../Dockerfile). The
[qualification suite](../../eda_tools/README.md) exercises the four-state and
counter corpus cases, compilation and runtime failure diagnostics, and VPI
module builds and loads with the packaged C and C++ helper and direct C
compiler. Run `python3 eda_tools/check_eda_tools.py --tools icarus` in the image.

Pins, license, compatibility with the other pinned tools, and supported/unsupported behavior are recorded in [EDA tool baseline](../eda-tool-baseline.md) and the probe results in [EDA tool qualification](../eda-tool-qualification.md).
