#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
yosys -Q -p 'read_verilog -sv src/intel_80486dx_cache.sv src/intel_80486dx_cache_controller.sv; synth -top intel_80486dx_cache_controller -run begin:fine -noabc; check -assert; stat'

yosys -Q -p 'read_verilog -sv src/intel_80486dx_bus32.sv; synth -top intel_80486dx_bus32 -noabc; check -assert; stat'
