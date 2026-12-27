#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$HERE/work/lint" "$HERE/work/obj"
echo '=== motorola_68030: lint ==='
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL --top-module motorola_68030 \
    "$HERE/src/motorola_68030.sv" > "$HERE/work/lint/rtl.log"
echo '=== motorola_68030: build & simulate ==='
verilator --cc --exe --build -j 0 --public-flat-rw -Wno-UNUSEDSIGNAL -O2 \
    --top-module motorola_68030 --Mdir "$HERE/work/obj" \
    "$HERE/src/motorola_68030.sv" "$HERE/tb/tb_m68030.cpp" -o Vmotorola_68030 >/dev/null
"$HERE/work/obj/Vmotorola_68030"
echo '=== motorola_68030 flow PASSED ==='
