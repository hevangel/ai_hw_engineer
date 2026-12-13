#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
yosys -Q -p 'read_verilog -sv src/i486_reference_cache.sv src/i486_reference_cache_controller.sv; synth -top i486_reference_cache_controller -run begin:fine -noabc; check -assert; stat'

yosys -Q -p 'read_verilog -sv src/i486_reference_bus32.sv; synth -top i486_reference_bus32 -noabc; check -assert; stat'
