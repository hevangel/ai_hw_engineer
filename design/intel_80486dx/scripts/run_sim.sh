#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
verilator --lint-only -Wall src/intel_80486dx_cache.sv
verilator --binary --timing --assert -Wall --top-module tb_top \
    --Mdir "$build_dir" src/intel_80486dx_cache.sv tb/tb_top.sv
"$build_dir/Vtb_top"
