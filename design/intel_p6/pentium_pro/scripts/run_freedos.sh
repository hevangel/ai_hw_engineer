#!/usr/bin/env bash
# scripts/run_freedos.sh [lockstep] [FD13-FloppyEdition.zip]
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
bin=${1:-work/core/lockstep}
archive=${2:-work/FD13-FloppyEdition.zip}
if [[ ! -f "$archive" && $# -lt 2 ]]; then
    curl -fsSL https://www.ibiblio.org/pub/micro/pc-stuff/freedos/files/distributions/1.3/official/FD13-FloppyEdition.zip -o "$archive"
fi
run_fixture() {
    as --32 "$@" tb/freedos.S -o work/freedos.o
    ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/freedos.o -o work/freedos_bios.bin
    python tb/freedos.py "$archive"
    local success
    success=$(nm work/freedos.o | awk '$3 == "success" {print "0x"$1}')
    "$bin" -free -n 4000000 -expect-hlt "$success" work/freedos.bin
}
echo 'Checking kernel load at 0060:0000'
run_fixture
echo 'Checking kernel startup through the INT 10h banner'
run_fixture --defsym KERNEL=1
