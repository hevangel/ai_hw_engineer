#!/usr/bin/env bash
# Each CPU shares memory with a second bus master that uses HOLD or RQ/GT, AHOLD
# and BOFF#. Checks locked operations, cache coherency, words at odd addresses
# and the update of Accessed, Dirty and Busy bits (tb/arbitration/README.md).
# Needs GNU binutils, python3 and Verilator.
# Usage: run_arbitration.sh [8086|8088|286|386dx|386sx|dlc|slc|ref|am486|cx486|am5x86|486dx|cx5x86|cx5x86wt|p5 ...]
#        (default: all)
# Environment: JOBS (processors), ARB_DESIGN_ROOT (another design/ tree to test).
set -euo pipefail
here=$(cd "$(dirname "$0")/../tb/arbitration" && pwd)
root=$(cd "${ARB_DESIGN_ROOT:-$here/../../..}" && pwd)
jobs_max=${JOBS:-$(nproc)}
models=("$@")
[ $# -gt 0 ] || models=(p5 am5x86 ref am486 cx486 486dx cx5x86 cx5x86wt 386dx 386sx dlc slc 286 8086 8088)
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

program() { # image, source, GEN, N, SMC, CROSS
    as --32 --defsym GEN="$3" --defsym N="$4" --defsym SMC="$5" --defsym CROSS="$6" "$here/$2.s" -o "$build/$1.o"
    ld -m elf_i386 -Ttext=0x8000 --oformat binary "$build/$1.o" -o "$build/$1.bin"
    { echo @8000; od -An -v -tx1 "$build/$1.bin"; } > "$build/$1.hex"
}
for gen in 86 286 386 486 586; do program "arb$gen" arb "$gen" 200 0 0; done
program arb586smc arb 586 60 1 0
for gen in 386 486 586; do program "pm$gen" pm "$gen" 1500 0 0; done
program pm586cross pm 586 300 0 1
for gen in 386 486 586; do program "tss$gen" tss "$gen" 300 0 0; done
program inta inta 286 0 0 0
program pm286 pm286 286 1500 0 0
program tss286 tss286 286 300 0 0
program pe286 pe286 286 300 0 0

i386=$root/intel_80386/intel_80386dx/src
x87=$root/intel_8087/src
ref=$root/i486_reference/src
am5=$root/amd_am5x86/amd_am5x86/src
cyrix=$root/cyrix_cx486
i8086=$root/intel_8086_8088
p5=$root/intel_pentium/p5
core=("$i386"/intel_80386_{pkg,decode,divider,core}.sv "$x87"/intel_8087{_alu,_trans,}.sv
      "$root/intel_80387/intel_80387dx/src/intel_80387_cpi.sv")
i486=("$ref"/i486_reference{_cache,_cache_controller,_bus32,}.sv)

compile() { # model, bench, then defines and sources
    verilator --binary --timing -Wno-fatal -Wno-lint -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN -j 2 -O3 \
        -CFLAGS "-O1" --top-module tb "-I$here" "-I$i386" "-I$x87" "-I$ref" \
        --Mdir "$build/$1" "+define+NAME=\"$1\"" "${@:3}" "$here/$2.sv" > "$build/$1.log" 2>&1
}
model() {
    case $1 in
        8086) compile 8086 tb86 "$i8086"/intel_8086/src/*.sv ;;
        8088) compile 8088 tb86 +define+I88 "$i8086"/intel_8086/src/*.sv "$i8086"/intel_8088/src/*.sv ;;
        286) compile 286 tb286 "-I$root/intel_80286/src" "$root"/intel_80286/src/*.sv ;;
        386dx) compile 386dx tb386 +define+DX "${core[@]}" "$i386"/intel_80386{_pfq,dx_bus,dx}.sv ;;
        386sx) compile 386sx tb386 +define+SX "${core[@]}" "$i386"/intel_80386{_pfq,sx_bus}.sv \
                   "$root/intel_80386/intel_80386sx/src/intel_80386sx.sv" ;;
        dlc) compile dlc tb386 +define+CYRIX "${core[@]}" "$i386"/intel_80386{_pfq,dx_bus}.sv \
                 "$cyrix"/common/src/*.sv "$cyrix"/cyrix_cx486dlc/src/*.sv ;;
        slc) compile slc tb386 +define+CYRIX +define+SX "${core[@]}" "$i386"/intel_80386{_pfq,sx_bus}.sv \
                 "$cyrix"/common/src/*.sv "$cyrix"/cyrix_cx486slc/src/*.sv ;;
        ref) compile ref tb486 "${core[@]}" "${i486[@]}" "$ref/i486_reference_native32.sv" ;;
        am486) compile am486 tb486 +define+AM486 "${core[@]}" "${i486[@]}" "$root"/amd_am486/amd_am486dx/src/*.sv ;;
        cx486) compile cx486 tb486 +define+CX486 "${core[@]}" "${i486[@]}" "$cyrix/common/src/cyrix_cx486_config.sv" \
                   "$cyrix"/cyrix_cx486dx/src/*.sv ;;
        486dx) compile 486dx tb486dx "$i386"/intel_80386_{pkg,decode,divider}.sv "$x87"/intel_8087{_alu,_trans,}.sv \
                   "$ref/i486_reference_cache.sv" \
                   "$root"/intel_80486dx/src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,_l1,_page_walk,_cached,}.sv ;;
        cx5x86 | cx5x86wt)
            local mode=(); [ "$1" = cx5x86wt ] || mode=(+define+WRITEBACK)
            compile "$1" tbcx5 "${mode[@]}" "$i386"/intel_80386_{pkg,decode,divider}.sv "$x87"/intel_8087{_alu,_trans,}.sv \
                "$root"/intel_80486dx/src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,_page_walk,}.sv \
                "$root"/cyrix_cx5x86/cyrix_cx5x86/src/cyrix_cx5x86{_config,_bpu,_prefetch,_l1,}.sv ;;
        am5x86) compile am5x86 tb486 +define+AM5X86 "$am5/amd_am5x86_pkg.sv" "${core[@]}" \
                    "$am5"/amd_am5x86{_cache,_cache_controller,_bus,_clock,_unit,}.sv ;;
        p5) compile p5 tbp5 "-I$p5/tb" "-I$p5/src" \
                "$p5"/src/p5{_pkg,_fpu_pkg,_agu,_apic,_biu,_btb,_core,_cpu,_d1,_dcache,_fetch,_fpu,_fpu_trans,_mmu,_perf,_prefetch,_tlb,_uop,_x86_alu}.sv \
                "$p5/tb/p5_bus_model.sv" ;;
        *) printf 'unknown model: %s\n' "$1" >&2; return 2 ;;
    esac
}

cases() { # model: one run per line, program and plusargs
    local seed mode
    case $1 in # the audit's directed cases
        ref) echo "arb486 +modes=7 +width=3 +seed=1" ;;&
        ref | am486 | cx486)
            for mode in 1 2; do echo "arb486 +modes=2 +width=$mode +ops=10 +aim"; done
            for mode in 1 2 4 7; do echo "pm486 +ops=c00 +gap=12 +modes=$mode"; done
            echo "tss486 +ops=400 +gap=12 +tss +modes=7" ;;
        am5x86) echo "pm486 +ops=c00 +gap=12 +wb +modes=7"; echo "pm486 +ops=c00 +gap=12 +modes=7"
                echo "tss486 +ops=400 +gap=12 +tss +wb +modes=7" ;;
        386dx | 386sx | dlc | slc) echo "pm386 +ops=c00 +gap=12"; echo "tss386 +ops=400 +gap=12 +tss" ;;
        486dx | cx5x86 | cx5x86wt)
            for mode in 1 2; do
                echo "pm486 +ops=c00 +gap=12 +modes=$mode"; echo "tss486 +ops=400 +gap=12 +tss +modes=$mode"
            done
            echo "arb486 +modes=3 +gap=15 +waits=0" ;;
        286) echo "arb286 +gap=30"; echo "arb286 +gap=30 +waits=0 +seed=2"; echo "inta +inta"
            for mode in 1 2; do
                echo "pm286 +ops=400 +gap=12 +seed=$mode"; echo "tss286 +ops=400 +gap=12 +tss +seed=$mode"
                echo "pe286 +pe +ops=10 +gap=10 +seed=$mode"
            done ;;
        p5)
            echo "arb586smc +n=60 +smc=1 +modes=1"; echo "arb586smc +n=60 +smc=1 +modes=2"
            echo "arb586smc +n=60 +smc=1 +modes=7 +waits=5"; echo "pm586cross +ops=600 +gap=40 +modes=1"
            echo "tss586 +ops=400 +gap=12 +tss +modes=7"
            echo "arb586smc +n=60 +smc=1 +pins"; echo "arb586smc +n=60 +smc=1 +pins +waits=5 +seed=2"
            for mode in 1 2 4 7; do echo "pm586 +ops=c00 +gap=12 +modes=$mode"; done ;;
    esac
    for seed in 1 2 3; do # random traffic
        case $1 in
            8086 | 8088) echo "arb86 +gap=40 +seed=$seed"; echo "arb86 +gap=40 +max +waits=0 +seed=$seed" ;;
            286) echo "arb286 +gap=40 +seed=1$seed" ;;
            386dx) echo "arb386 +gap=30 +na=1 +b16=1 +seed=$seed"; echo "arb386 +gap=20 +split +seed=$seed" ;;
            386sx) echo "arb386 +gap=30 +na=1 +waits=0 +seed=$seed"; echo "arb386 +seed=$seed" ;;
            dlc) echo "arb386 +gap=30 +b16=1 +seed=$seed" ;;
            slc) echo "arb386 +gap=30 +seed=$seed" ;;
            486dx | cx5x86 | cx5x86wt) for mode in 1 2 3; do echo "arb486 +modes=$mode +seed=$seed"; done ;;
            ref | am486 | cx486) for mode in 1 2 4 7; do echo "arb486 +modes=$mode +width=$((seed - 1)) +seed=$seed"; done ;;
            am5x86) for mode in 1 2 4 7; do
                        echo "arb486 +wb +modes=$mode +seed=$seed"; echo "arb486 +modes=$mode +width=3 +seed=$seed"
                    done ;;
            p5) for mode in 1 2 4 7; do echo "arb586 +modes=$mode +seed=$seed"; done ;;
        esac
    done
}

pids=()
for name in "${models[@]}"; do
    while [ "$(jobs -pr | wc -l)" -ge "$(((jobs_max + 1) / 2))" ]; do sleep 0.2; done
    model "$name" & pids+=("$!")
done
for index in "${!pids[@]}"; do
    wait "${pids[$index]}" || { tail -n 30 "$build/${models[$index]}.log" >&2; exit 1; }
done

one() { # directory, number, model, image, plusargs
    local log=$1/run-$2.log
    if "$1/$3/Vtb" "+img=$1/$4.hex" "${@:5}" > "$log" 2>&1 && grep -q '^PASS' "$log" &&
       ! grep -qE 'WRONG|FAIL|PROTOCOL|DEADLOCK|did not halt|note: CPU did' "$log"; then
        echo pass > "$1/run-$2.result"
    else
        { echo "FAIL: ${*:3}"; tail -n 12 "$log"; } > "$1/run-$2.result"
    fi
}
export -f one
number=1000
for name in "${models[@]}"; do
    while read -r line; do number=$((number + 1)); echo "$build $number $name $line"; done < <(cases "$name")
done > "$build/list"
number=$(wc -l < "$build/list")
xargs -P "$jobs_max" -L 1 bash -c 'one "$@"' _ < "$build/list"
passed=$(cat "$build"/run-*.result | grep -c '^pass$' || true)
if [ "$passed" -eq "$number" ]; then
    printf 'PASS: bus arbitration, %s runs (%s)\n' "$number" "${models[*]}"
else
    cat "$build"/run-*.result | grep -v '^pass$'
    printf 'FAIL: bus arbitration, %s of %s runs passed\n' "$passed" "$number"
    exit 1
fi
