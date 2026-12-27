#!/usr/bin/env bash
# Protection, privilege, task-switch, virtual-8086 and debug cases on the 80286,
# the shared 80386 core (i386, and ref in the 486 profile), the 80486DX pipeline
# (pipe) and the Pentium (p5). Needs GNU binutils, python3 and Verilator.
# Usage: run_privilege.sh [-v] [i286|i386|ref|pipe|p5 ...]   (default: all)
set -euo pipefail
cd "$(dirname "$0")/../.."
verbose=()
if [ "${1:-}" = -v ]; then verbose=(-v); shift; fi
models=("$@")
[ $# -gt 0 ] || models=(i286 i386 ref pipe p5)
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

shared=intel_80386/intel_80386dx/src
x87=intel_8087/src
pentium=intel_pentium/p5
cases=i486_reference/tb/privilege
core=("$shared"/intel_80386_{pkg,decode,divider}.sv "$x87"/intel_8087{_alu,_trans,}.sv)
port=intel_80387/intel_80387dx/src/intel_80387_cpi.sv

compile() { # model, bench, then defines and sources
    verilator --binary --timing -Wno-fatal -Wno-lint -Wno-TIMESCALEMOD -j 2 --top-module probe_priv \
        --Mdir "$build/$1" "${@:3}" "$cases/$2.sv" > "$build/$1.log" 2>&1
}
model() {
    case $1 in
        i286) compile i286 probe_priv +define+I286 intel_80286/src/intel_80286{,_access_check,_alu,_bus_owner,_cached_reference,_code_check,_code_load,_decimal,_ea,_event_control,_muldiv,_segment_check,_segment_load,_shift}.sv ;;
        i386) compile i386 probe_priv +define+I386 -I"$shared" -I"$x87" "${core[@]}" "$shared/intel_80386_core.sv" \
                  "$port" intel_80386/intel_80386dx/tb/i386_sys.sv ;;
        ref) compile ref probe_priv -I"$shared" -I"$x87" "${core[@]}" "$shared/intel_80386_core.sv" "$port" \
                 i486_reference/src/i486_reference{_cache,_cache_controller,}.sv ;;
        pipe) compile pipe probe_priv +define+PIPE -I"$x87" "${core[@]}" i486_reference/src/i486_reference_cache.sv \
                  intel_80486dx/src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,,_l1,_page_walk,_cached}.sv ;;
        p5) compile p5 probe_p5 -I"$pentium/tb" -I"$pentium/src" \
                "$pentium"/src/p5{_pkg,_fpu_pkg,_agu,_apic,_biu,_btb,_core,_cpu,_d1,_dcache,_fetch,_fpu,_fpu_trans,_mmu,_perf,_prefetch,_tlb,_uop,_x86_alu}.sv \
                "$pentium/tb/p5_bus_model.sv" ;;
        *) printf 'unknown model: %s\n' "$1" >&2; return 2 ;;
    esac
}
pids=()
for name in "${models[@]}"; do
    while [ "$(jobs -pr | wc -l)" -ge 2 ]; do sleep 0.2; done
    model "$name" & pids+=("$!")
done
for index in "${!pids[@]}"; do
    wait "${pids[$index]}" || { tail -n 30 "$build/${models[$index]}.log" >&2; exit 1; }
done

result=0
suite() { # title, image base, case module, then the models it runs on with their profiles
    local duts=() entry name
    for entry in "${@:4}"; do
        name=${entry%%:*}
        [[ " ${models[*]} " != *" $name "* ]] || duts+=("$name=$build/$name/Vprobe_priv${entry#"$name"}")
    done
    [ "${#duts[@]}" -gt 0 ] || return 0
    printf '%s\n' "$1"
    python3 -B "$cases/run_cases.py" "$build/$3" "$2" "$3" "${duts[@]}" "${verbose[@]}" || result=1
}
suite "32-bit protected mode and V86" base32.s cases32 i386:386 ref pipe p5:p5
suite "Debug, x87 operands and exception delivery" base32.s cases_debug i386:386 ref pipe p5:p5
suite "80286 protected mode" base16.s cases16 i286:286 i386:386 ref:386 p5:p5
suite "Pentium features" base32.s casesp5 p5:p5
[ "$result" -eq 0 ] && printf 'PASS: protection cases (%s)\n' "${models[*]}" || printf 'FAIL: protection cases\n'
exit "$result"
