#!/usr/bin/env bash
# The same sequential memory oracle checks both data cache organizations.
set -euo pipefail
cd "$(dirname "$0")/../../pentium_pro"
mkdir -p work
for member in pro sl264; do
    opts=()
    if [[ $member == sl264 ]]; then opts=(-DPENTIUM_II); fi
    dir=work/cache-$member
    verilator --binary --timing -j 1 --output-split 0 --timescale 1ns/1ps \
        -Wno-fatal -Wno-lint -Wno-style -CFLAGS "-std=c++20" "${opts[@]}" \
        --top-module tb_mob --Mdir "$dir" src/p6_{pkg,rat,rob,rs,ooo,mob}.sv tb/tb_mob.sv \
        >"$dir.log" 2>&1 || { tail -15 "$dir.log"; exit 1; }
    for seed in $(seq 1 "${SEEDS:-3}"); do
        "$dir"/Vtb_mob +seed="$seed" +n=200000
        "$dir"/Vtb_mob +seed="$seed" +n=200000 +agent
    done
done
verilator --binary -j 1 --timing --output-split 0 -CFLAGS "-std=c++20" -DPENTIUM_II \
    --top-module tb_l1i --Mdir work/sl264-l1i src/p6_pkg.sv src/p6_icache.sv \
    ../pentium_ii/tb/tb_l1i.sv >work/sl264-l1i.log 2>&1 || { tail -15 work/sl264-l1i.log; exit 1; }
work/sl264-l1i/Vtb_l1i
