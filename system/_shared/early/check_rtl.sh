#!/bin/sh
# Lint and coarse synthesis, preserving memories rather than expanding them into flops.
set -eu
cd "$(dirname "$0")/../.."
if [ "$#" -eq 0 ]; then
    for config in */host/panel.json; do
        set -- "$@" "${config%%/*}"
    done
fi
for machine in "$@"; do
    case "$machine" in *[!a-z0-9_]*) exit 2;; esac
    test -f "$machine/host/panel.json"
    echo "Checking $machine"
    "${VERILATOR:-verilator}" --lint-only -Wall -I_shared/early "$machine/src/system_top.sv"
    "${YOSYS:-yosys}" -q -p "read_verilog -sv -I_shared/early $machine/src/system_top.sv; synth -top system_top -run begin:fine; check -assert"
done
