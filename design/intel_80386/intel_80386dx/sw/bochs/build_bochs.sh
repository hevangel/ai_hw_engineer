#!/bin/sh
# Build the trace oracle: Bochs 2.8 (tag REL_2_8_FINAL) as an 80386
# (cpu-level 3) with the rtltrace instrumentation (rtltrace.patch).
#   build_bochs.sh [src-dir] [prefix]     defaults: /opt/src/bochs, /opt/bochs386
set -eu
here=$(cd "$(dirname "$0")" && pwd)
src=${1:-/opt/src/bochs}; prefix=${2:-/opt/bochs386}
# CPU_LEVEL=4 builds the 486-level oracle used for the exception-16 check
# (CR0.NE = 1 raises #MF where a 386 with ERROR# wired to the 387 does).
if [ ! -d "$src/.git" ]; then
  git clone --depth 1 --branch REL_2_8_FINAL https://github.com/bochs-emu/Bochs "$src"
  (cd "$src" && git apply "$here/rtltrace.patch")
fi
cd "$src/bochs"
./configure --enable-cpu-level=${CPU_LEVEL:-3} --disable-x86-64 --enable-instrumentation=instrument/rtltrace \
  --with-nogui --disable-debugger --disable-smp --enable-pci --disable-plugins \
  --prefix="$prefix" > configure.log
make -j"$(nproc)" > make.log
make install > install.log
echo "built $prefix/bin/bochs"
