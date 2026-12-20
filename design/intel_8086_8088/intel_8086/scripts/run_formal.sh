#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/formal"
cd "$DESIGN_DIR/formal"
# JOINT_ONLY=1 skips the per-module ALU, EU and BIU runs.
if [ "${JOINT_ONLY:-0}" != 1 ]; then
    for design in intel_8086_alu intel_8086 intel_8086_biu; do
        for task in bmc prove cover; do
            echo "=== Intel 8086 formal: $design $task ==="
            sby -f -d "$DESIGN_DIR/work/formal/${design}_$task" "$design.sby" "$task"
        done
    done
fi

# Joint EU + BIU association checks (PR 324 review item 4). The tasks are
# independent and each takes minutes, so they run in parallel; every log is
# kept and the script fails if any task fails. Set JOINT_TASKS to run a
# subset (for example to split a regression across sessions).
JOINT_TASKS=${JOINT_TASKS:-"bmc_odd_read bmc_odd_write bmc_xchg bmc_io bmc_inta bmc_rep_stos bmc_les bmc_call_m cover_odd_read cover_odd_write cover_xchg cover_io cover_inta cover_rep_stos cover_les cover_call_m"}
echo "=== Intel 8086 formal: intel_8086_joint ($JOINT_TASKS) ==="
pids=""
for task in $JOINT_TASKS; do
    sby -f -d "$DESIGN_DIR/work/formal/intel_8086_joint_$task" intel_8086_joint.sby "$task" \
        > "$DESIGN_DIR/work/formal/intel_8086_joint_$task.log" 2>&1 &
    pids="$pids $!:$task"
done
failed=""
for entry in $pids; do
    if wait "${entry%%:*}"; then
        echo "PASS intel_8086_joint ${entry#*:}"
    else
        echo "FAIL intel_8086_joint ${entry#*:} (see work/formal/intel_8086_joint_${entry#*:}.log)"
        failed="$failed ${entry#*:}"
    fi
done
if [ -n "$failed" ]; then
    echo "Intel 8086 joint formal failed:$failed"
    exit 1
fi
