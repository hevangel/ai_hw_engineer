#!/usr/bin/env bash
# x87 programs against Unicorn: test_fp.sh LOCKSTEP [programs]
set -euo pipefail
cd "$(dirname "$0")/.."
bin=$1; n=${2:-200}
rm -rf work/fpp
mkdir -p work/fpp
cat > work/fpp/one.sh <<'S'
bin=$1; s=$2; f=work/fpp/$s
python tb/gen_fp.py $s $f.bin && timeout 300 $bin -r $s $f.bin > $f.log 2>&1 && rm $f.bin || { echo "FAIL $f"; grep -v '^000' $f.log | head; exit 1; }
S
seq 1 "$n" | xargs -P "${JOBS:-4}" -I{} sh work/fpp/one.sh "$bin" {}
echo "PASS: $n programs with x87 instructions"
