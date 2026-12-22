#!/bin/sh
# One fixture of scripts/run_core.sh: run_core_job.sh KIND SEED.
# Prints one result line; exits nonzero on any mismatch.
set -eu
kind=$1
seed=$2
dir=work/jobs/$kind-$seed
rm -rf "$dir"
mkdir -p "$dir"
log=work/logs/$kind-$seed.log
run() {
    case $kind in
        core32) python3 tb/test_core32.py "${P5_CORE_COUNT:-1500}" "$seed" "$dir" ;;
        sys) python3 -c "import sys; sys.path.insert(0, 'tb'); import test_core_sys as t; t.main(300, $seed, '$dir')" ;;
        x87) python3 tb/test_core_x87.py 1500 "$seed" "$dir" ;;
        arch) python3 tb/test_core_arch.py "$dir"; work/arch_obj/Vtb_arch "+dir=$dir"; return ;;
        fpu) python3 tb/test_fpu_unit.py "$seed" 1 "$dir/v.txt"; work/fpu/obj/Vtb_fpu "+vectors=$dir/v.txt"; return ;;
        trans) python3 tb/test_fpu_unit.py "$seed" 2 "$dir/v.txt" trans; work/fpu/obj/Vtb_fpu "+vectors=$dir/v.txt"; return ;;
    esac
    work/replay_core/Vtb_replay "+dir=$dir"
}
if (set -e; run) > "$log" 2>&1 && grep -qE '^(PASS|tb_fpu: PASS)' "$log"; then
    echo "$kind $seed: $(grep -E '^(PASS|tb_fpu: PASS)' "$log" | tail -1)"
else
    echo "$kind $seed: FAIL (see $log)"
    tail -8 "$log"
    exit 1
fi
