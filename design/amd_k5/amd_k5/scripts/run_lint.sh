#!/usr/bin/env bash
# Verilator lint of the chip, and a check that the generated files are current.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
for model in 0 1 2 3; do
    verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -GMODEL=$model \
        -y src --top-module amd_k5 $packages src/amd_k5.sv
done
copy=$(mktemp -d)
trap 'rm -rf "$copy"' EXIT
cp -r src scripts ucode "$copy"
(cd "$copy" && "$PYTHON" scripts/k5_uasm.py > /dev/null && "$PYTHON" scripts/k5_fprom.py > /dev/null)
diff -r src "$copy/src"
echo "PASS: lint of Models 0 to 3; microcode and constant ROMs are current"
