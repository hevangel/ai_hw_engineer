#!/usr/bin/env bash
# scripts/run_freedos.sh [lockstep|--package|--sl264] [FD13-FloppyEdition.zip]
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
bin=${1:-work/core/lockstep}
archive=${2:-work/FD13-FloppyEdition.zip}
if [[ ! -f "$archive" && $# -lt 2 ]]; then
    curl -fsSL https://www.ibiblio.org/pub/micro/pc-stuff/freedos/files/distributions/1.3/official/FD13-FloppyEdition.zip -o "$archive"
fi
run_fixture() {
    local mode=$1 limit=4000000 success
    local obj="work/freedos_$mode.o" bios="work/freedos_${mode}_bios.bin"
    shift
    as --32 "$@" tb/freedos.S -o "$obj"
    ld -melf_i386 -Ttext=0 -e 0 --oformat binary "$obj" -o "$bios"
    python tb/freedos.py "$archive" "$mode" "$bios"
    success=$(nm "$obj" | awk '$3 == "success" {print "0x"$1}')
    if [[ "$mode" == package ]]; then
        "$package_sim" +freedos "$success"
    else
        if [[ "$mode" == shell ]]; then limit=16000000; fi
        "$bin" -free -tty -n "$limit" -expect-hlt "$success" work/freedos.bin
    fi
}
if [[ "$bin" == --package || "$bin" == --sl264 ]]; then
    package_sim=work/reset/Vp6_chip
    extra=()
    if [[ "$bin" == --sl264 ]]; then
        package_sim=work/sl264/obj/Vp6_chip
        extra=(--defsym FLUSH_ON_SUCCESS=1)
    fi
    echo 'Checking FreeDOS from the package reset vector'
    run_fixture package --defsym KERNEL=1 --defsym SHELL=1 --defsym PACKAGE=1 "${extra[@]}"
    exit
fi
echo 'Checking kernel load at 0060:0000'
run_fixture loader
echo 'Checking kernel startup through the INT 10h banner'
run_fixture kernel --defsym KERNEL=1
echo 'Checking the FreeCOM prompt, VER response and second prompt'
run_fixture shell --defsym KERNEL=1 --defsym SHELL=1
