#!/bin/sh
# Verilator -Wall lint of the synthesizable RTL; any warning fails.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
echo "== lint (verilator -Wall) ati_egaw_gate"
verilator --lint-only -Wall --top-module ati_egaw_gate "$ROOT/src/ati_egaw_gate.sv"
echo "PASS: lint clean"
