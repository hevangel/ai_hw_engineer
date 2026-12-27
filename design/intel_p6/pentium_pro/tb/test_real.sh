#!/usr/bin/env bash
# Real-mode programs with segment loads and far transfers, against Unicorn: test_real.sh LOCKSTEP [programs]
set -euo pipefail
cd "$(dirname "$0")/.."
bin=$1; n=${2:-200}
rm -rf work/real
mkdir -p work/real
cat > work/real/one.sh <<'S'
bin=$1; s=$2; f=work/real/$s
k=; [ $((s % 2)) = 0 ] && k=irq
python tb/gen_real.py $s $f.bin $k && timeout 300 $bin -r $s $f.bin > $f.log 2>&1 && rm $f.bin || { echo "FAIL $f"; grep -v '^000' $f.log | head; exit 1; }
S
seq 1 "$n" | xargs -P "${JOBS:-4}" -I{} sh work/real/one.sh "$bin" {}
echo "PASS: $n real-mode programs with segment loads, far transfers and interrupts"
