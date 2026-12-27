#!/bin/sh
# Assemble the set-up firmware and run it on the board, with two different
# memory populations. Needs GNU binutils besides Verilator.
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
as --32 fw/setup.s -o work/setup.o
ld -m elf_i386 -Ttext=0xF0000 --oformat binary work/setup.o -o work/setup.rom
[ "$(wc -c <work/setup.rom)" -eq 65536 ] || { echo "ROM is not 64 KB" >&2; exit 1; }
. scripts/build.sh
run() {
    ./work/obj/saturn +bios=work/setup.rom +chipset "+dram=$1" +cycles=100000000 \
        "+debug=$2" | tee work/setup.log
    grep -q "^PASS" work/setup.log
    grep -q "SETUP PASS" work/setup.log
    grep -q "$3" work/setup.log
}
run 10,9,0,0,0 "SETUP PASS" "DRAM 0A MB, rows 08 02 00 00 00"
run 9,0,11,10,9 "SETUP PASS" "DRAM 2C MB, rows 02 00 20 08 02"
echo "set-up firmware: PASS"
