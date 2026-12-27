#!/usr/bin/env bash
# Programs that raise and handle exceptions, against Unicorn: test_exc.sh LOCKSTEP [programs]
set -euo pipefail
cd "$(dirname "$0")/.."
bin=$1; n=${2:-100}
rm -rf work/exc
mkdir -p work/exc
cat > work/exc/one.sh <<'S'
bin=$1; s=$2; kind=$3; f=work/exc/$kind-$s
python tb/gen_exc.py $s $f.bin $(echo $kind | tr + ' ') && timeout 300 $bin -r $s $f.bin > $f.log 2>&1 && rm $f.bin || { echo "FAIL $f"; grep -v '^000' $f.log | head; exit 1; }
S
for s in $(seq 1 "$n"); do echo "$bin $s flat"; echo "$bin $s paging"; echo "$bin $s flat+irq"; echo "$bin $s paging+irq"; done | xargs -P "${JOBS:-4}" -L1 sh work/exc/one.sh
echo "PASS: $((n * 4)) programs with exceptions, half of them with paging, half with interrupts"
cat work/exc/*+irq-*.log | awk '/^interrupts:/ { i += $2; m += $4 } END { if (i == 0 || m == 0) exit 1; print "PASS: " i " interrupts and " m " NMI taken" }'
