#!/bin/sh
set -e
cd "$(dirname "$0")/.."
. scripts/sources.sh
mkdir -p work
verilator --cc --exe --build -j 4 $VFLAGS --Mdir work/sim --top-module intel_82424tx_core \
    -o sim $SRC "$PWD/tb/tb_main.cpp" >work/build.log 2>&1 || { cat work/build.log; exit 1; }
./work/sim/sim
verilator --cc --exe --build -j 4 $VFLAGS --Mdir work/sim_host --top-module host_top \
    -CFLAGS "-DVcdc_bridge=Vhost_top" -o sim $SRC tb/host_top.sv ../intel_82423tx/src/dpu_fifo.sv ../intel_82423tx/src/intel_82423tx.sv "$PWD/tb/tb_host.cpp" >work/build_host.log 2>&1 || { cat work/build_host.log; exit 1; }
./work/sim_host/sim
verilator --cc --exe --build -j 4 $VFLAGS --Mdir work/sim_pci --top-module cdc_pci \
    -o sim $SRC "$PWD/tb/tb_pci.cpp" >work/build_pci.log 2>&1 || { cat work/build_pci.log; exit 1; }
./work/sim_pci/sim
# With the 82378IB and the cores it uses (and their waivers).
D=$(cd ../.. && pwd)
verilator --cc --exe --build -j 4 $VFLAGS -Wno-TIMESCALEMOD -Wno-VARHIDDEN --Mdir work/sim_link --top-module link_top \
    -o sim $SRC tb/link_top.sv ../intel_82423tx/src/*.sv ../src/intel_420tx_host.sv ../intel_82378ib/src/*.sv "$D/intel_8259/src/intel_8259.sv" \
    "$D/intel_8237/src/intel_8237.sv" "$D/intel_8253_8254/src/intel_8253_8254.sv" \
    "$PWD/tb/tb_link.cpp" >work/build_link.log 2>&1 || { cat work/build_link.log; exit 1; }
./work/sim_link/sim
verilator --cc --exe --build -j 4 $VFLAGS --Mdir work/sim_dram --top-module cdc_dram \
    -o sim $SRC "$PWD/tb/tb_dram.cpp" >work/build_dram.log 2>&1 || { cat work/build_dram.log; exit 1; }
./work/sim_dram/sim
verilator --cc --exe --build -j 4 $VFLAGS --Mdir work/sim_target --top-module target_top \
    -o sim $SRC tb/target_top.sv ../intel_82423tx/src/dpu_fifo.sv ../intel_82423tx/src/intel_82423tx.sv "$PWD/tb/tb_target.cpp" >work/build_target.log 2>&1 || { cat work/build_target.log; exit 1; }
./work/sim_target/sim
verilator --cc --exe --build -j 4 $VFLAGS --Mdir work/sim_l2 --top-module cdc_l2 \
    -CFLAGS "-I$PWD/tb" -o sim $SRC "$PWD/tb/tb_l2.cpp" >work/build_l2.log 2>&1 || { cat work/build_l2.log; exit 1; }
./work/sim_l2/sim
verilator --cc --exe --build -j 4 $VFLAGS --Mdir work/sim_post --top-module post_top \
    -o sim $SRC tb/post_top.sv ../intel_82423tx/src/dpu_fifo.sv ../intel_82423tx/src/intel_82423tx.sv "$PWD/tb/tb_post.cpp" >work/build_post.log 2>&1 || { cat work/build_post.log; exit 1; }
./work/sim_post/sim
verilator --cc --exe --build -j 4 $VFLAGS --Mdir work/sim_mpost --top-module mpost_top \
    -CFLAGS "-I$PWD/tb" -o sim $SRC tb/mpost_top.sv ../intel_82423tx/src/dpu_fifo.sv ../intel_82423tx/src/intel_82423tx.sv "$PWD/tb/tb_mpost.cpp" >work/build_mpost.log 2>&1 || { cat work/build_mpost.log; exit 1; }
./work/sim_mpost/sim
