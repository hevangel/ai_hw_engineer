#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
yosys -Q -p 'read_verilog -sv src/intel_80486dx_cache.sv; synth -top intel_80486dx_cache -run begin:fine -noabc; check -assert; stat'
