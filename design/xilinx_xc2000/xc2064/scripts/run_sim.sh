#!/bin/sh
# Build the XC2064 testbench with Verilator and run every scenario.
# Usage: scripts/run_sim.sh [quick]   (quick: TEST1 slave load + LCA check only)
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK="$DESIGN_DIR/work/sim"
REFS="$DESIGN_DIR/work/refs"
ORACLE="python3 $SCRIPT_DIR/xc2064_oracle.py"
VERILATOR=${VERILATOR:-verilator}
mkdir -p "$WORK"

"$SCRIPT_DIR/fetch_refs.sh"

echo "=== check generated configuration map is current ==="
python3 "$SCRIPT_DIR/gen_cfg_map.py" "$REFS/XC2064-def.txt" "$WORK/xc2064_cfg_map.sv"
cmp "$WORK/xc2064_cfg_map.sv" "$DESIGN_DIR/src/xc2064_cfg_map.sv"

echo "=== build (Verilator) ==="
SRCS="$DESIGN_DIR/src/xc2064_pkg.sv $DESIGN_DIR/src/xc2064_cfg_map.sv $DESIGN_DIR/src/xc2064_clb.sv \
$DESIGN_DIR/src/xc2064_iob.sv $DESIGN_DIR/src/xc2064_config.sv $DESIGN_DIR/src/xc2064_blocks.sv $DESIGN_DIR/tb/tb_top.sv"
# shellcheck disable=SC2086
$VERILATOR --binary --timing -j 0 -Wno-fatal -Wno-UNOPTFLAT -Wno-WIDTHCONCAT -O2 \
    --top-module tb_top -Mdir "$WORK/obj" -o tb_xc2064 $SRCS > "$WORK/build.log" 2>&1 || {
    cat "$WORK/build.log"; exit 1; }
SIM="$WORK/obj/tb_xc2064"

PASS=0
FAIL=0
run() {  # run <name> <plusargs...>
    name=$1; shift
    if "$SIM" "$@" > "$WORK/$name.log" 2>&1 && grep -q 'TEST PASSED' "$WORK/$name.log"; then
        PASS=$((PASS + 1)); grep -E 'INFO|TEST' "$WORK/$name.log" | sed "s/^/  [$name] /"
    else
        FAIL=$((FAIL + 1)); echo "  [$name] FAILED"; tail -20 "$WORK/$name.log"
    fi
}
check() {  # check <name> <oracle args...>
    name=$1; shift
    if $ORACLE "$@" > "$WORK/$name.chk" 2>&1; then
        PASS=$((PASS + 1)); sed "s/^/  [$name] /" "$WORK/$name.chk"
    else
        FAIL=$((FAIL + 1)); echo "  [$name] FAILED"; cat "$WORK/$name.chk"
    fi
}

echo "=== XACT TEST1 bitstream: slave load, memory and LCA decode ==="
$ORACLE rbt2bits "$REFS/TEST1.RBT" "$WORK/test1.bits" "$WORK/test1.frames"
run test1_slave +TEST=load +MODE=0 +BITS="$WORK/test1.bits" +DUMP="$WORK/test1.dump"
check test1_mem check-mem "$WORK/test1.dump" "$WORK/test1.frames"
check test1_lca check-lca "$WORK/test1.dump" "$REFS/TEST1.LCA" "$REFS/XC2064-def.txt"

if [ "${1:-}" != quick ]; then
    echo "=== configuration modes (TEST1 bitstream) ==="
    for m in 1 2 3 4; do
        run "test1_mode$m" +TEST=load +MODE=$m +BITS="$WORK/test1.bits" +DUMP="$WORK/test1_m$m.dump"
        check "test1_mode${m}_mem" check-mem "$WORK/test1_m$m.dump" "$WORK/test1.frames"
    done

    echo "=== protocol scenarios (random frames) ==="
    $ORACLE stream "$REFS/XC2064-def.txt" 11 "$WORK/rand1.bits" "$WORK/rand1.frames"
    $ORACLE stream "$REFS/XC2064-def.txt" 12 "$WORK/rand2.bits" "$WORK/rand2.frames"
    $ORACLE stream "$REFS/XC2064-def.txt" 13 "$WORK/chain.bits" "$WORK/chain.frames" --devices 2
    $ORACLE stream "$REFS/XC2064-def.txt" 14 "$WORK/bad.bits" "$WORK/bad.frames" --drop-frame
    run rand_slave +TEST=load +MODE=0 +BITS="$WORK/rand1.bits" +DUMP="$WORK/rand1.dump"
    check rand_slave_mem check-mem "$WORK/rand1.dump" "$WORK/rand1.frames"
    for m in 0 1 4; do
        run "daisy_mode$m" +TEST=daisy +MODE=$m +BITS="$WORK/chain.bits" \
            +DUMP="$WORK/chain0_m$m.dump" +DUMP2="$WORK/chain1_m$m.dump"
        check "daisy_mode${m}_lead" check-mem "$WORK/chain0_m$m.dump" "$WORK/chain.frames"
        check "daisy_mode${m}_slave" check-mem "$WORK/chain1_m$m.dump" "$WORK/chain.frames.1"
    done
    run abort +TEST=abort +MODE=0 +BITS="$WORK/rand1.bits" +DUMP="$WORK/abort.dump"
    check abort_mem check-mem "$WORK/abort.dump" "$WORK/rand1.frames"
    run reprog +TEST=reprog +MODE=0 +BITS="$WORK/rand1.bits" +BITS2="$WORK/rand2.bits" +DUMP="$WORK/reprog.dump"
    check reprog_mem check-mem "$WORK/reprog.dump" "$WORK/rand2.frames"
    run badstream +TEST=badstream +MODE=0 +BITS="$WORK/bad.bits"

    echo "=== CLB/IOB behavior: random configurations vs reference model ==="
    for seed in 1 2 3 4; do
        mkdir -p "$WORK/vec$seed"
        $ORACLE gen-vec "$REFS/XC2064-def.txt" "$seed" "$WORK/vec$seed"
        run "vec${seed}_pwrdwn" +TEST=pwrdwn +MODE=0 +BITS="$WORK/vec$seed/vec.bits"
        run "vec$seed" +TEST=vectors +MODE=0 +BITS="$WORK/vec$seed/vec.bits" \
            +STIM="$WORK/vec$seed/vec.stim" +OUT="$WORK/vec$seed/vec.out"
        check "vec${seed}_check" check-vec "$WORK/vec$seed/vec.expect" "$WORK/vec$seed/vec.out"
    done
fi

echo "=== full chip: interconnect generated from the committed graph is current ==="
python3 "$SCRIPT_DIR/gen_routing.py" "$DESIGN_DIR/src/xc2064_graph.json" "$WORK/xc2064_route.sv" "$WORK/xc2064_route_index.json" >/dev/null
cmp "$WORK/xc2064_route.sv" "$DESIGN_DIR/src/xc2064_route.sv"
cmp "$WORK/xc2064_route_index.json" "$DESIGN_DIR/src/xc2064_route_index.json"

echo "=== full chip: build (Verilator, XC2064_FULL_CHIP) ==="
# shellcheck disable=SC2086
$VERILATOR --binary --timing -j 0 -Wno-fatal -Wno-UNOPTFLAT -Wno-WIDTHCONCAT -O2 -DXC2064_FULL_CHIP \
    --top-module tb_top -Mdir "$WORK/obj_full" -o tb_full $SRCS "$DESIGN_DIR/src/xc2064_route.sv" \
    "$DESIGN_DIR/src/xc2064.sv" > "$WORK/build_full.log" 2>&1 || { cat "$WORK/build_full.log"; exit 1; }
SIM="$WORK/obj_full/tb_full"
INDEX="$DESIGN_DIR/src/xc2064_route_index.json"

echo "=== full chip: XACT TEST1 nets and interconnect ==="
run full_test1 +TEST=load +MODE=0 +BITS="$WORK/test1.bits" +DUMP="$WORK/full_test1.dump" +ROUTE="$WORK/full_test1.route"
check full_test1_mem check-mem "$WORK/full_test1.dump" "$WORK/test1.frames"
check full_test1_nets check-nets "$WORK/full_test1.route" "$INDEX" "$REFS/TEST1.LCA" "$WORK/full_test1.dump"
check full_test1_route check-route "$WORK/full_test1.route" "$DESIGN_DIR/tb/xact_expect/TEST1.expect"

if [ "${1:-}" != quick ]; then
    echo "=== full chip: XACT bitstreams (openxc2064) ==="
    for n in AND_OR BIG BIG2 COUNTER LUT2 LUT3 LUT4 LUT_TEST PIN_FIND; do
        $ORACLE bit2bits "$REFS/$n.BIT" "$WORK/$n.bits" "$WORK/$n.frames" > /dev/null
        run "xact_$n" +TEST=load +MODE=0 +BITS="$WORK/$n.bits" +DUMP="$WORK/$n.dump" +ROUTE="$WORK/$n.route"
        check "xact_${n}_mem" check-mem "$WORK/$n.dump" "$WORK/$n.frames"
        check "xact_${n}_route" check-route "$WORK/$n.route" "$DESIGN_DIR/tb/xact_expect/$n.expect"
    done

    echo "=== full chip: pin-level designs ==="
    DESIGNS="python3 $SCRIPT_DIR/xc2064_designs.py"
    for seed in 1 2 3; do
        mkdir -p "$WORK/designs$seed"
        for d in logic counter shift iob; do
            D="$WORK/designs$seed"
            $DESIGNS "$d" "$DESIGN_DIR/src/xc2064_graph.json" "$REFS/XC2064-def.txt" "$seed" "$D" > "$D/$d.gen"
            run "pin_${d}_$seed" +TEST=pinvec +MODE=0 +BITS="$D/$d.bits" +STIM="$D/$d.stim" +OUT="$D/$d.out"
            if $DESIGNS check "$D/$d.expect" "$D/$d.out" > "$D/$d.chk" 2>&1; then
                PASS=$((PASS + 1)); sed "s/^/  [pin_${d}_$seed] /" "$D/$d.gen" "$D/$d.chk"
            else
                FAIL=$((FAIL + 1)); echo "  [pin_${d}_$seed] FAILED"; cat "$D/$d.chk"
            fi
        done
    done
fi

echo "=== simulation summary: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
