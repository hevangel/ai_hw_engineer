#!/bin/sh
# Mutation controls: each mutant is applied to a COPY of the RTL (formal/ and src/ are copied
# to work/mutation/<name>/) and the formal bmc task, or the native test bench, must fail.
# A mutant that passes is a hole in the checks and fails this script.
# usage: run_mutation.sh [formal|tests|all]   (default all)
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
MODE=${1:-all}
BASE="$DESIGN_DIR/work/mutation"
mkdir -p "$BASE"
rc=0

# mutate NAME FILE 'sed expression' : copy src/formal, apply the edit, fail if nothing changed
mutate() {
    dir="$BASE/$1"
    rm -rf "$dir"; mkdir -p "$dir"
    cp -r "$DESIGN_DIR/src" "$DESIGN_DIR/formal" "$dir/"
    sed -i "$3" "$dir/src/$2"
    if cmp -s "$dir/src/$2" "$DESIGN_DIR/src/$2"; then echo "ERROR: mutant $1 did not apply"; exit 1; fi
}
formal_mutant() { # NAME SBY DEPTH EXPECT-ASSERT-PATTERN
    dir="$BASE/$1"
    sed -i "s/^bmc: depth .*/bmc: depth $3/" "$dir/formal/$2"
    if (cd "$dir/formal" && sby -f -d "$dir/out" "$2" bmc > "$dir/sby.log" 2>&1); then
        echo "MUTATION ERROR: $1 survived formal bmc"; rc=1
    elif grep -Eq "failed assertion.*$4" "$dir/sby.log"; then
        echo "mutant $1 killed by formal: $(grep -Eo 'failed assertion [^ ]*' "$dir/sby.log" | head -1 | sed 's/.*check_//')"
    else
        echo "MUTATION ERROR: $1 failed without the expected assertion ($4)"; tail -n 5 "$dir/sby.log"; rc=1
    fi
}

if [ "$MODE" = formal ] || [ "$MODE" = all ]; then
    # ---- native top
    mutate native_sync2 intel_8080_native.sv 's/assign sync_o = ts == S_T1;/assign sync_o = ts == S_T1 || ts == S_T2;/'
    formal_mutant native_sync2 intel_8080_native.sby 12 'native_props'
    mutate native_wr_repeat intel_8080_native.sv 's/assign wr_n_o = !wr_win;/assign wr_n_o = !(wr_win || (wr_cyc \&\& ts == S_T4));/'
    formal_mutant native_wr_repeat intel_8080_native.sby 24 'native_props'
    mutate native_dbin_ext intel_8080_native.sv 's/(ts == S_T2 || ts == S_TW || ts == S_T3);$/(ts == S_T2 || ts == S_TW || ts == S_T3 || ts == S_T4);/'
    formal_mutant native_dbin_ext intel_8080_native.sby 24 'native_props'
    mutate native_ei_delay intel_8080_native.sv "s/assign ei_eff = retire_o ? (op_q == 8'hfb) : ei_blk_q;/assign ei_eff = 1'b0;/"
    formal_mutant native_ei_delay intel_8080_native.sby 28 'native_props'
    mutate native_hlda_early intel_8080_native.sv 's/if (hold_i) begin hold_lat <= 1.b1; if (!wr_cyc) hlda_q <= 1.b1; end/if (hold_i) begin hold_lat <= 1'"'"'b1; hlda_q <= 1'"'"'b1; end/'
    formal_mutant native_hlda_early intel_8080_native.sby 28 'native_props'
    mutate native_halt_wake intel_8080_native.sv 's/else if (c_req || irq_la) ts <= S_T1;/else if (c_req) ts <= S_T1;/'
    formal_mutant native_halt_wake intel_8080_native.sby 28 'native_props'
    mutate native_xthl_order intel_8080.sv 's/bus_addr_o=state==X_WLO ? sp : sp+16.d1;/bus_addr_o=state==X_WHI ? sp : sp+16'"'"'d1;/; s/bus_wdata_o=state==X_WLO ? push_value\[7:0\] : push_value\[15:8\];/bus_wdata_o=state==X_WHI ? push_value[7:0] : push_value[15:8];/'
    formal_mutant native_xthl_order intel_8080_native.sby 32 'props'
    # T1 prediction uses the raw INT pin instead of the synchronized int_q the core samples
    mutate native_predict_int intel_8080_native.sv 's/assign irq_la = int_q \&\& inte_o \&\& !ei_eff;/assign irq_la = int_i \&\& inte_o \&\& !ei_eff;/'
    formal_mutant native_predict_int intel_8080_native.sby 28 'native_props'
    # ---- functional top
    mutate func_xthl_order intel_8080.sv 's/bus_addr_o=state==X_WLO ? sp : sp+16.d1;/bus_addr_o=state==X_WHI ? sp : sp+16'"'"'d1;/; s/bus_wdata_o=state==X_WLO ? push_value\[7:0\] : push_value\[15:8\];/bus_wdata_o=state==X_WHI ? push_value[7:0] : push_value[15:8];/'
    formal_mutant func_xthl_order intel_8080.sby 32 'props'
    mutate func_halt_status intel_8080.sv "s/bus_status_o=halted_o ? 8'h8a : 8'h02;/bus_status_o=halted_o ? 8'h88 : 8'h02;/"
    formal_mutant func_halt_status intel_8080.sby 16 'props'
    # interrupt-supplied operand bytes reported as plain memory reads (82h, previous contract)
    mutate func_inta_operand intel_8080.sv "s/bus_intack_o=1; bus_status_o=8'h03; end/bus_intack_o=1; end/"
    formal_mutant func_inta_operand intel_8080.sby 16 'props'
fi

if [ "$MODE" = tests ] || [ "$MODE" = all ]; then
    # Native test bench must reject sequencer and XTHL-order mutants (and a core mutant).
    for m in xthl_order ei_delay hold_early predict_int inta_operand; do
        case $m in
            xthl_order) mutate "t_$m" intel_8080.sv 's/bus_addr_o=state==X_WLO ? sp : sp+16.d1;/bus_addr_o=state==X_WHI ? sp : sp+16'"'"'d1;/; s/bus_wdata_o=state==X_WLO ? push_value\[7:0\] : push_value\[15:8\];/bus_wdata_o=state==X_WHI ? push_value[7:0] : push_value[15:8];/' ;;
            ei_delay) mutate "t_$m" intel_8080_native.sv "s/assign ei_eff = retire_o ? (op_q == 8'hfb) : ei_blk_q;/assign ei_eff = 1'b0;/" ;;
            predict_int) mutate "t_$m" intel_8080_native.sv 's/assign irq_la = int_q \&\& inte_o \&\& !ei_eff;/assign irq_la = int_i \&\& inte_o \&\& !ei_eff;/' ;;
            inta_operand) mutate "t_$m" intel_8080.sv "s/bus_intack_o=1; bus_status_o=8'h03; end/bus_intack_o=1; end/" ;;
            hold_early) mutate "t_$m" intel_8080_native.sv 's/if (hold_i) begin hold_lat <= 1.b1; if (!wr_cyc) hlda_q <= 1.b1; end/if (hold_i) begin hold_lat <= 1'"'"'b1; hlda_q <= 1'"'"'b1; end/' ;;
        esac
        dir="$BASE/t_$m"
        verilator --binary --timing --top-module tb_native -j 4 -Wno-fatal -Wno-WIDTH -MAKEFLAGS CFG_CXXFLAGS_PCH_I=-include \
            --Mdir "$dir/obj" -o native -I"$DESIGN_DIR/tb" \
            "$dir/src/intel_8080_alu.sv" "$dir/src/intel_8080.sv" "$dir/src/intel_8080_native.sv" \
            "$DESIGN_DIR/tb/tb_native.sv" > "$dir/build.log" 2>&1 || { tail -20 "$dir/build.log"; exit 1; }
        (cd "$DESIGN_DIR" && "$dir/obj/native" +CSV="$DESIGN_DIR/scripts/i8080_timing.csv" > "$dir/native.log" 2>&1) || true
        if grep -q '^NATIVE TIMING FAILED' "$dir/native.log"; then
            echo "mutant t_$m killed by native tests: $(grep -m1 '^FAIL' "$dir/native.log" | cut -c1-110)"
        else
            echo "MUTATION ERROR: t_$m survived the native tests"; rc=1
        fi
    done
fi
if [ "$rc" -eq 0 ]; then echo 'MUTATION CONTROLS PASSED: every mutant was rejected'; fi
exit "$rc"
