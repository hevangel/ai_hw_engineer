#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
cache=src/intel_80486dx_cache.sv
controller=src/intel_80486dx_cache_controller.sv

run_test() {
    local top=$1
    shift
    verilator --binary --timing --assert -Wall --top-module "$top" \
        --Mdir "$build_dir/$top" "$@" "tb/$top.sv"
    "$build_dir/$top/V$top"
}

verilator --lint-only -Wall "$cache" "$controller"
run_test tb_top "$cache"
run_test tb_cache_controller "$cache" "$controller"
run_test tb_bus32 src/intel_80486dx_bus32.sv

shared=../intel_80386/intel_80386dx/src
cpi=../intel_80387/intel_80387dx/src
x87=../intel_8087/src
shared_rtl=(
    "$shared/intel_80386_pkg.sv"
    "$shared/intel_80386_decode.sv"
    "$shared/intel_80386_divider.sv"
    "$shared/intel_80386_core.sv"
    "$x87/intel_8087_alu.sv"
    "$x87/intel_8087_trans.sv"
    "$x87/intel_8087.sv"
    "$cpi/intel_80387_cpi.sv"
)
as --32 tb/reset_program.s -o "$build_dir/reset_program.o"
objcopy -O binary -j .text "$build_dir/reset_program.o" "$build_dir/reset_program.bin"
od -An -v -tx1 "$build_dir/reset_program.bin" > "$build_dir/reset_program.hex"
verilator --lint-only -Wall --top-module intel_80486dx -I"$shared" -I"$x87" \
    "${shared_rtl[@]}" "$cache" "$controller" src/intel_80486dx.sv
verilator --binary --timing --assert -Wall -j 2 --top-module tb_processor -I"$shared" -I"$x87" \
    --Mdir "$build_dir/tb_processor" "${shared_rtl[@]}" "$cache" "$controller" \
    src/intel_80486dx.sv src/intel_80486dx_bus32.sv tb/tb_processor.sv
"$build_dir/tb_processor/Vtb_processor" "+rom=$build_dir/reset_program.hex"
"$build_dir/tb_processor/Vtb_processor" "+rom=$build_dir/reset_program.hex" +native

verilator --lint-only -Wall --top-module intel_80486dx_native32 -I"$shared" -I"$x87" \
    "${shared_rtl[@]}" "$cache" "$controller" src/intel_80486dx.sv \
    src/intel_80486dx_bus32.sv src/intel_80486dx_native32.sv
