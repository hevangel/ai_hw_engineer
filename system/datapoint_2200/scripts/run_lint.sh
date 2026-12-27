#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
[ -f /opt/eda/env.sh ] && . /opt/eda/env.sh
verilator --lint-only -Wall -I"$SYSTEM/src" --top-module datapoint_2200_top "$SYSTEM"/src/*.sv
verilator --lint-only -Wall -I"$SYSTEM/src" --top-module processor_dut "$SYSTEM"/src/dp_*.sv "$SYSTEM/tb/processor_dut.sv" -Wno-MULTITOP
echo "Lint: no warnings"
