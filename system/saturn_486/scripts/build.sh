# Build the board model, work/obj/saturn. Sourced from the system folder.
. scripts/sources.sh
mkdir -p work
verilator --cc --exe --build -j 4 -Wno-fatal -Wno-TIMESCALEMOD --unroll-count 512 --unroll-stmts 100000 -O3 --x-assign fast --x-initial fast --noassert \
    -CFLAGS "-I$PWD/$cdc/tb -O3 -march=native" -MAKEFLAGS OPT_FAST=-O3 -I$x386 -I$x87 --Mdir work/obj \
    --top-module saturn_486 -o saturn $CPU_SRC $CDC_SRC $SIO_SRC \
    src/saturn_486.sv "$PWD/tb/tb_saturn.cpp" >work/build.log 2>&1 \
    || { cat work/build.log; exit 1; }
