#!/usr/bin/env bash
# Generic synthesis of the member-specific blocks. The arrays stay as
# memories, so the controller is mapped only down to coarse cells.
set -eu
cd "$(dirname "$0")/.."
yosys -Q -p 'read_verilog -sv src/amd_am5x86_pkg.sv src/amd_am5x86_cache.sv src/amd_am5x86_cache_controller.sv; synth -top amd_am5x86_cache_controller -run begin:fine -noabc; check -assert; stat' &
controller=$!
yosys -Q -p 'read_verilog -sv src/amd_am5x86_pkg.sv src/amd_am5x86_bus.sv; synth -top amd_am5x86_bus -noabc; check -assert; stat' &
bus=$!
wait "$controller"
wait "$bus"
printf '%s\n' "PASS: cache controller and bus unit synthesis"
