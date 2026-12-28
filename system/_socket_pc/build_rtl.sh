#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
here=$PWD
design=$here/../../design
mkdir -p work
if (( $# == 0 )); then set -- p5 dx sx amd cyrix; fi
for model in "$@"; do
    cd "$design"
    x=intel_8087/src
    c=intel_80386/intel_80386dx/src
    r=i486_reference/src
    src=(-I"$x" -I"$c" "$c"/intel_80386_{pkg,decode,divider}.sv "$x"/intel_8087{,_alu,_trans}.sv)
    case "$model" in
        p5)
            cd intel_pentium/p5
            source scripts/core_sources.sh
            # The shared P5 manifest is a whitespace-separated source list.
            src=(-DP5 $P5_CPU_SRC) ;;
        dx)
            src+=(-DDX "$r/i486_reference_cache.sv" intel_80486dx/src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,,_l1,_page_walk,_cached}.sv) ;;
        sx|amd|cyrix)
            core=$c/intel_80386_core.sv
            if [[ $(verilator --version) == "Verilator 5.032 "* ]]; then
                # V3Delayed crashes on an inlined function in an NBA array
                # index. Evaluate the same function once in C_SETR's block.
                tmp=$here/work/${model}-core.sv
                sed 's/gpr\[ridx((N), (SZ))\] <=/logic [2:0] wr_index; wr_index = ridx((N), (SZ)); gpr[wr_index] <=/' "$core" > "$tmp.new"
                if ! cmp -s "$tmp.new" "$tmp"; then mv "$tmp.new" "$tmp"; fi
                core=$tmp
            fi
            src+=("$core" intel_80387/intel_80387dx/src/intel_80387_cpi.sv
                "$r"/i486_reference{,_cache,_cache_controller}.sv)
            case "$model" in
                sx) src+=(-DSX -DCPU_MODULE=intel_80486sx intel_i486/intel_80486sx/src/intel_80486sx.sv) ;;
                amd) src+=(-DCPU_MODULE=amd_am486dx amd_am486/amd_am486dx/src/amd_am486dx.sv) ;;
                cyrix) src+=(-DCPU_MODULE=cyrix_cx486dx cyrix_cx486/common/src/cyrix_cx486_config.sv
                    cyrix_cx486/cyrix_cx486dx/src/cyrix_cx486dx.sv) ;;
            esac ;;
        *) echo "Unknown CPU: $model" >&2; exit 2 ;;
    esac
    ym=$design/yamaha_ym3812/src
    src+=("$ym"/{ym3812_tables_pkg,ym3812_dac_enc,yamaha_ym3812}.sv
        "$design/adlib_msc/src/adlib_msc.sv" "$design/intel_8255/src/intel_8255.sv"
        "$here/rtl/socket_pc.sv")
    verilator --cc --exe --build -j "${JOBS:-2}" --top-module socket_pc \
        -Wno-SYMRSVDWORD -Wno-UNOPTFLAT -Wno-PINMISSING -Wno-TIMESCALEMOD --Mdir "$here/work/$model" \
        "${src[@]}" "$here/rtl/host.cpp" -o simulator
done
