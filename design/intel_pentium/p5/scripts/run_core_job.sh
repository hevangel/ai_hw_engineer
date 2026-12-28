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
        core32) python3 tb/test_core32.py "${P5_CORE_COUNT:-1500}" "$seed" "$dir" || return ;;
        sys) python3 -c "import sys; sys.path.insert(0, 'tb'); import test_core_sys as t; t.main(300, $seed, '$dir')" || return ;;
        x87) python3 tb/test_core_x87.py 1500 "$seed" "$dir" || return ;;
        resume) python3 tb/test_checkpoint.py "$seed" "$dir" || return ;;
        pipe) python3 tb/test_core_pipe.py 6 "$seed" "$dir" || return ;;
        fpipe) python3 tb/test_core_fpipe.py 8 "$seed" "$dir" || return ;;
        arch) python3 tb/test_core_arch.py "$dir" && work/arch_obj/Vtb_arch "+dir=$dir" &&
              work/arch_obj/Vtb_arch "+dir=$dir" +boff +waits=4 &&
              work/arch_obj/Vtb_arch "+dir=$dir" +snoop +boff +waits=4; return ;;
        events | debug | vm | fpu | fpuirq) python3 tb/test_core_system.py "$kind" "$dir" && work/arch_obj/Vtb_arch "+dir=$dir" &&
              work/arch_obj/Vtb_arch "+dir=$dir" +boff +waits=4 &&
              work/arch_obj/Vtb_arch "+dir=$dir" +snoop +boff +waits=4; return ;;
        # Exact counts of bus cycles or clocks: no second bus master
        cache | tlb | fpclk) python3 tb/test_core_system.py "$kind" "$dir" && work/arch_obj/Vtb_arch "+dir=$dir" &&
              work/arch_obj/Vtb_arch "+dir=$dir" +boff +waits=4; return ;;
        apic) python3 tb/test_core_system.py apic "$dir" && work/apic_obj/Vtb_arch "+dir=$dir" &&
              work/apic_obj/Vtb_arch "+dir=$dir" +boff +waits=4; return ;;
        x87ref) python3 tb/test_fpu_unit.py "$seed" 1 "$dir/v.txt" && work/fpu/obj/Vtb_fpu "+vectors=$dir/v.txt" && work/fpu/obj/Vtb_fpu "+vectors=$dir/v.txt" +pipe; return ;;
        x87hw) python3 tb/test_fpu_hw.py replay tb/x87_hw_vectors.txt.xz "$dir/v.txt" && work/fpu/obj_p5/Vtb_fpu "+vectors=$dir/v.txt" && work/fpu/obj_p5/Vtb_fpu "+vectors=$dir/v.txt" +pipe; return ;;
        x87pipe) work/fpu/obj_pipe/Vtb_fpu_pipe "+seed=$seed" "+count=${P5_FPU_PIPE_COUNT:-300000}"; return ;;
        trans) python3 tb/test_fpu_unit.py "$seed" 2 "$dir/v.txt" trans && work/fpu/obj/Vtb_fpu "+vectors=$dir/v.txt"; return ;;
    esac
    # As the program sets CR0.CD; caches always on without wait states; slow
    # bus with BOFF# and write-through pages; caches on without pairing;
    # and another bus master with a second cache (tb/p5_snooper.svh).
    work/replay_core/Vtb_replay "+dir=$dir" &&
    work/replay_core/Vtb_replay "+dir=$dir" +cache +waits=0 &&
    work/replay_core/Vtb_replay "+dir=$dir" +cache +wt +boff +waits=5 &&
    work/replay_core/Vtb_replay "+dir=$dir" +cache +single &&
    work/replay_core/Vtb_replay "+dir=$dir" +cache +snoop &&
    work/replay_core/Vtb_replay "+dir=$dir" +cache +snoop +wt +boff +waits=5
}
# `set -e` does not apply inside a condition, so every step returns its status.
if run > "$log" 2>&1 && grep -qE '^(PASS|tb_fpu: PASS)' "$log"; then
    echo "$kind $seed: $(grep -E '^(PASS|tb_fpu: PASS)' "$log" | tail -1)"
else
    echo "$kind $seed: FAIL (see $log)"
    tail -8 "$log"
    exit 1
fi
