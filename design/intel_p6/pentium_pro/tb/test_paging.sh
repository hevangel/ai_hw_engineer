#!/usr/bin/env bash
# Programs with paging, against Unicorn: test_paging.sh LOCKSTEP [programs]
set -euo pipefail
cd "$(dirname "$0")/.."
bin=$1; n=${2:-40}
mkdir -p work/page
cat > work/page/one.sh <<'S'
bin=$1; s=$2; kind=$3; fault=$4; f=work/page/$kind-$fault-$s
python tb/gen_p6.py $s 1500 32 $f.src && python tb/gen_page.py $s $f.src $f.bin $kind $fault && timeout 300 $bin -r $s $f.bin > $f.log 2>&1 && rm $f.src $f.bin || { echo "FAIL $f"; tail -15 $f.log; exit 1; }
S
{
    for s in $(seq 1 "$n"); do
        for k in 4k pae 4m pae2m; do echo "$bin $s $k run"; done
        echo "$bin $((s + 100)) 4k fault"; echo "$bin $((s + 200)) pae fault"
    done
} | xargs -P "${JOBS:-4}" -L1 sh work/page/one.sh
# Programs that map pages themselves and use them at once
for s in $(seq 1 "$n"); do
    f=work/page/pte-$s
    python tb/gen_pte.py $s $f.bin && timeout 300 $bin -r $s $f.bin > $f.log 2>&1 && rm $f.bin || { echo "FAIL $f"; tail -15 $f.log; exit 1; }
done
echo "PASS: $n programs that write their own page tables"
# Count only this invocation. A previous, longer run may have left logs.
faults=0
for s in $(seq 1 "$n"); do
    for log in work/page/4k-fault-$((s + 100)).log work/page/pae-fault-$((s + 200)).log; do
        if grep -q '^page fault' "$log"; then faults=$((faults + 1)); fi
    done
done
echo "PASS: $((n * 6)) programs with paging, $faults of $((n * 2)) ended in a page fault"
