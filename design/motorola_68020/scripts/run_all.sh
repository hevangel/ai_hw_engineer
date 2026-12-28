#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$HERE/work/lint" "$HERE/work/obj"
echo '=== motorola_68020: lint ==='
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL --top-module motorola_68020 \
    "$HERE/src/motorola_68020.sv" > "$HERE/work/lint/rtl.log"
echo '=== motorola_68020: build & simulate ==='
verilator --cc --exe --build -j 0 --public-flat-rw -Wno-UNUSEDSIGNAL -O2 \
    --top-module motorola_68020 --Mdir "$HERE/work/obj" \
    "$HERE/src/motorola_68020.sv" "$HERE/tb/tb_m68020.cpp" -o Vmotorola_68020 >/dev/null
"$HERE/work/obj/Vmotorola_68020"
echo '=== motorola_68020 flow PASSED ==='
